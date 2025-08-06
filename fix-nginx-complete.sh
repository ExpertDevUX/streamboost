
#!/bin/bash

# Complete Nginx Fix Script - Fixes all nginx configuration and systemd issues

set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

print_step() {
    echo -e "${GREEN}[FIX]${NC} $1"
}

print_info() {
    echo -e "${BLUE}[INFO]${NC} $1"
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

check_root() {
    if [[ $EUID -ne 0 ]]; then
        print_error "This script must be run as root (use sudo)"
        exit 1
    fi
}

cleanup_nginx() {
    print_step "Cleaning up nginx processes and services..."
    
    # Stop all nginx processes
    systemctl stop nginx || true
    pkill -f nginx || true
    sleep 3
    
    # Remove old PID files
    rm -f /var/run/nginx.pid /run/nginx.pid /usr/local/nginx/logs/nginx.pid
    
    print_info "Nginx cleanup completed"
}

fix_nginx_config() {
    print_step "Creating corrected nginx configuration..."
    
    # Backup existing config
    if [[ -f /etc/nginx/nginx.conf ]]; then
        cp /etc/nginx/nginx.conf /etc/nginx/nginx.conf.backup.$(date +%Y%m%d_%H%M%S)
    fi
    
    # Create directories
    mkdir -p /var/log/nginx /var/run /var/www/html/streams/{hls,dash,recordings}
    
    # Create corrected nginx configuration
    cat > /etc/nginx/nginx.conf << 'EOF'
user www-data;
worker_processes auto;
error_log /var/log/nginx/error.log warn;
pid /var/run/nginx.pid;

events {
    worker_connections 1024;
    use epoll;
    multi_accept on;
}

http {
    include /etc/nginx/mime.types;
    default_type application/octet-stream;

    # Logging
    log_format main '$remote_addr - $remote_user [$time_local] "$request" '
                    '$status $body_bytes_sent "$http_referer" '
                    '"$http_user_agent" "$http_x_forwarded_for"';

    access_log /var/log/nginx/access.log main;

    # Basic settings
    sendfile on;
    tcp_nopush on;
    tcp_nodelay on;
    keepalive_timeout 65;
    types_hash_max_size 2048;
    client_max_body_size 100M;
    server_tokens off;

    # Gzip compression
    gzip on;
    gzip_vary on;
    gzip_min_length 1024;
    gzip_comp_level 6;
    gzip_types
        text/plain
        text/css
        text/xml
        text/javascript
        application/json
        application/javascript
        application/xml+rss
        application/atom+xml
        image/svg+xml
        application/vnd.apple.mpegurl
        video/mp2t;

    # Rate limiting
    limit_req_zone $binary_remote_addr zone=api:10m rate=10r/s;
    limit_req_zone $binary_remote_addr zone=streaming:10m rate=5r/s;

    server {
        listen 80;
        server_name _;
        
        # Security headers
        add_header X-Content-Type-Options nosniff;
        add_header X-Frame-Options SAMEORIGIN;
        add_header X-XSS-Protection "1; mode=block";

        # CORS headers
        add_header Access-Control-Allow-Origin * always;
        add_header Access-Control-Allow-Methods 'GET, POST, OPTIONS, PUT, DELETE' always;
        add_header Access-Control-Allow-Headers 'DNT,User-Agent,X-Requested-With,If-Modified-Since,Cache-Control,Content-Type,Range,Authorization' always;
        add_header Access-Control-Expose-Headers 'Content-Length,Content-Range' always;

        # Handle preflight OPTIONS requests
        if ($request_method = 'OPTIONS') {
            add_header Access-Control-Allow-Origin * always;
            add_header Access-Control-Allow-Methods 'GET, POST, OPTIONS, PUT, DELETE' always;
            add_header Access-Control-Allow-Headers 'DNT,User-Agent,X-Requested-With,If-Modified-Since,Cache-Control,Content-Type,Range,Authorization' always;
            add_header Access-Control-Max-Age 1728000;
            add_header Content-Type 'text/plain; charset=utf-8';
            add_header Content-Length 0;
            return 204;
        }

        # Proxy to Vite dev server (frontend)
        location / {
            proxy_pass http://127.0.0.1:5000;
            proxy_http_version 1.1;
            proxy_set_header Upgrade $http_upgrade;
            proxy_set_header Connection 'upgrade';
            proxy_set_header Host $host;
            proxy_set_header X-Real-IP $remote_addr;
            proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
            proxy_set_header X-Forwarded-Proto $scheme;
            proxy_cache_bypass $http_upgrade;
            proxy_read_timeout 86400;
        }

        # API endpoints - proxy to Node.js backend
        location /api/ {
            limit_req zone=api burst=20 nodelay;
            
            proxy_pass http://127.0.0.1:3001;
            proxy_http_version 1.1;
            proxy_set_header Upgrade $http_upgrade;
            proxy_set_header Connection 'upgrade';
            proxy_set_header Host $host;
            proxy_set_header X-Real-IP $remote_addr;
            proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
            proxy_set_header X-Forwarded-Proto $scheme;
            proxy_cache_bypass $http_upgrade;
            proxy_read_timeout 86400;
        }

        # WebSocket for real-time updates
        location /ws/ {
            proxy_pass http://127.0.0.1:8080;
            proxy_http_version 1.1;
            proxy_set_header Upgrade $http_upgrade;
            proxy_set_header Connection "upgrade";
            proxy_set_header Host $host;
            proxy_set_header X-Real-IP $remote_addr;
            proxy_set_header X-Forwarded-For $proxy_add_x_forwarded_for;
            proxy_set_header X-Forwarded-Proto $scheme;
            proxy_read_timeout 86400;
        }

        # Stream files
        location /streams/ {
            limit_req zone=streaming burst=30 nodelay;
            
            alias /var/www/html/streams/;
            
            # HLS files
            location ~* \.m3u8$ {
                add_header Content-Type 'application/vnd.apple.mpegurl; charset=utf-8' always;
                add_header Cache-Control 'no-cache, no-store, must-revalidate' always;
                expires -1;
            }
            
            location ~* \.ts$ {
                add_header Content-Type 'video/mp2t' always;
                add_header Cache-Control 'max-age=10' always;
                expires 10s;
            }
            
            # DASH files
            location ~* \.mpd$ {
                add_header Content-Type 'application/dash+xml; charset=utf-8' always;
                add_header Cache-Control 'no-cache, no-store, must-revalidate' always;
                expires -1;
            }
            
            location ~* \.m4s$ {
                add_header Content-Type 'video/iso.segment' always;
                add_header Cache-Control 'max-age=10' always;
                expires 10s;
            }

            location ~* \.mp4$ {
                add_header Content-Type 'video/mp4' always;
                add_header Cache-Control 'max-age=3600' always;
                expires 1h;
            }
            
            # Enable range requests
            add_header Accept-Ranges bytes;
        }

        # Health check
        location /health {
            access_log off;
            return 200 "healthy\n";
            add_header Content-Type text/plain;
        }
    }
}
EOF

    print_info "Nginx configuration created"
}

fix_systemd_service() {
    print_step "Creating corrected systemd service..."
    
    # Find nginx binary
    NGINX_BIN=""
    if [[ -f /usr/bin/nginx ]]; then
        NGINX_BIN="/usr/bin/nginx"
    elif [[ -f /usr/sbin/nginx ]]; then
        NGINX_BIN="/usr/sbin/nginx"
        ln -sf /usr/sbin/nginx /usr/bin/nginx
    elif [[ -f /usr/local/nginx/sbin/nginx ]]; then
        NGINX_BIN="/usr/local/nginx/sbin/nginx"
        ln -sf /usr/local/nginx/sbin/nginx /usr/bin/nginx
    else
        print_error "Nginx binary not found!"
        exit 1
    fi
    
    # Create corrected systemd service
    cat > /etc/systemd/system/nginx.service << 'EOF'
[Unit]
Description=The NGINX HTTP and reverse proxy server
After=network.target remote-fs.target nss-lookup.target

[Service]
Type=forking
PIDFile=/var/run/nginx.pid
ExecStartPre=/usr/bin/nginx -t
ExecStart=/usr/bin/nginx
ExecReload=/bin/kill -s HUP $MAINPID
ExecStop=/bin/kill -s QUIT $MAINPID
KillMode=mixed
KillSignal=SIGTERM
PrivateTmp=true
TimeoutStartSec=10
TimeoutStopSec=10

[Install]
WantedBy=multi-user.target
EOF

    systemctl daemon-reload
    print_info "Systemd service configuration fixed"
}

start_backend_service() {
    print_step "Starting Node.js backend service..."
    
    # Check if backend is running
    if ! pgrep -f "node.*server.js" > /dev/null; then
        cd /root/streampanel.github.io
        nohup node server.js > /var/log/node-backend.log 2>&1 &
        sleep 2
        
        if pgrep -f "node.*server.js" > /dev/null; then
            print_info "Node.js backend started"
        else
            print_error "Failed to start Node.js backend"
        fi
    else
        print_info "Node.js backend already running"
    fi
}

test_and_start_nginx() {
    print_step "Testing and starting nginx..."
    
    # Test configuration
    if ! nginx -t; then
        print_error "Nginx configuration test failed"
        exit 1
    fi
    
    # Set proper permissions
    chown -R www-data:www-data /var/www/html 2>/dev/null || true
    chmod -R 755 /var/www/html
    
    # Enable and start service
    systemctl enable nginx
    systemctl start nginx
    
    # Wait and check status
    sleep 5
    
    if systemctl is-active --quiet nginx; then
        print_info "✓ Nginx started successfully"
    else
        print_error "✗ Nginx failed to start"
        systemctl status nginx --no-pager -l
        exit 1
    fi
}

display_status() {
    print_step "Final status check..."
    
    echo
    print_info "=== Service Status ==="
    
    # Check Nginx
    if systemctl is-active --quiet nginx; then
        print_info "✓ Nginx is running"
    else
        print_error "✗ Nginx is not running"
    fi
    
    # Check Node.js backend
    if pgrep -f "node.*server.js" > /dev/null; then
        print_info "✓ Node.js backend is running"
    else
        print_error "✗ Node.js backend is not running"
    fi
    
    # Check Vite dev server
    if curl -s http://127.0.0.1:5000 > /dev/null 2>&1; then
        print_info "✓ Vite dev server is accessible"
    else
        print_error "✗ Vite dev server is not accessible"
        print_info "Run 'npm run dev' in Replit to start Vite"
    fi
    
    echo
    print_info "=== Access URLs ==="
    print_info "Application: http://103.82.23.191/"
    print_info "Backend API: http://103.82.23.191/api/"
    print_info "Health Check: http://103.82.23.191/health"
    
    echo
    print_info "=== Management Commands ==="
    print_info "Restart nginx: sudo systemctl restart nginx"
    print_info "Check status: sudo systemctl status nginx"
    print_info "View logs: sudo journalctl -u nginx -f"
}

# Main execution
print_step "Starting complete nginx fix..."

check_root
cleanup_nginx
fix_nginx_config
fix_systemd_service
start_backend_service
test_and_start_nginx
display_status

print_step "Nginx fix completed successfully!"
