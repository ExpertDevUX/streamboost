
#!/bin/bash

# Stream Portable - Nginx Fix Script
# Fixes nginx systemd service and configuration issues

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

print_warning() {
    echo -e "${YELLOW}[WARNING]${NC} $1"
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

stop_nginx_services() {
    print_step "Stopping all nginx processes..."
    
    # Stop systemd service if running
    systemctl stop nginx || true
    
    # Kill any remaining nginx processes
    pkill -f nginx || true
    
    # Wait for processes to stop
    sleep 2
    
    print_info "Nginx processes stopped"
}

fix_nginx_directories() {
    print_step "Creating and fixing nginx directories..."
    
    # Create necessary directories
    mkdir -p /usr/local/nginx/logs
    mkdir -p /usr/local/nginx/conf
    mkdir -p /var/log/nginx
    mkdir -p /run/nginx
    
    # Create PID directory
    mkdir -p /var/run
    
    # Set proper permissions
    chown -R www-data:www-data /usr/local/nginx/logs 2>/dev/null || chown -R nginx:nginx /usr/local/nginx/logs 2>/dev/null || true
    chown -R www-data:www-data /var/log/nginx 2>/dev/null || chown -R nginx:nginx /var/log/nginx 2>/dev/null || true
    
    print_info "Nginx directories created and configured"
}

update_nginx_config() {
    print_step "Updating nginx configuration..."
    
    # Backup existing config
    if [[ -f /etc/nginx/nginx.conf ]]; then
        cp /etc/nginx/nginx.conf /etc/nginx/nginx.conf.backup
    fi
    
    # Update the nginx.conf to fix PID path and add missing directives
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

    # Buffer settings
    client_body_buffer_size 128k;
    client_header_buffer_size 1k;
    large_client_header_buffers 4 4k;
    output_buffers 1 32k;
    postpone_output 1460;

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

    upstream backend {
        server 127.0.0.1:3001;
        keepalive 32;
    }

    server {
        listen 80;
        server_name _;
        
        # Security headers
        add_header X-Content-Type-Options nosniff;
        add_header X-Frame-Options SAMEORIGIN;
        add_header X-XSS-Protection "1; mode=block";

        # CORS headers for streaming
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

        # Frontend application
        location / {
            root /var/www/html;
            try_files $uri $uri/ /index.html;
            
            # Cache control for app
            location ~* \.(js|css|png|jpg|jpeg|gif|ico|svg)$ {
                expires 1y;
                add_header Cache-Control "public, immutable";
            }
        }

        # API endpoints with rate limiting
        location /api/ {
            limit_req zone=api burst=20 nodelay;
            
            proxy_pass http://backend;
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

        # HLS streams with optimized caching
        location /streams/hls/ {
            limit_req zone=streaming burst=30 nodelay;
            
            alias /var/www/html/streams/hls/;
            
            # HLS specific headers
            add_header Cache-Control 'no-cache, no-store, must-revalidate' always;
            add_header Pragma 'no-cache' always;
            add_header Expires '0' always;
            add_header Access-Control-Allow-Origin * always;
            
            # MIME types for HLS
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
            
            # Enable range requests for better seeking
            add_header Accept-Ranges bytes;
        }

        # DASH streams with optimized caching
        location /streams/dash/ {
            limit_req zone=streaming burst=30 nodelay;
            
            alias /var/www/html/streams/dash/;
            
            # DASH specific headers
            add_header Cache-Control 'no-cache, no-store, must-revalidate' always;
            add_header Access-Control-Allow-Origin * always;
            
            # MIME types for DASH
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

        # Recordings
        location /streams/recordings/ {
            alias /var/www/html/streams/recordings/;
            add_header Content-Type 'video/x-flv';
            add_header Cache-Control 'max-age=3600';
        }

        # Health check
        location /health {
            access_log off;
            return 200 "healthy\n";
            add_header Content-Type text/plain;
        }

        # Stats page
        location /stats {
            rtmp_stat all;
            rtmp_stat_stylesheet stat.xsl;
            add_header Access-Control-Allow-Origin * always;
        }

        location /stat.xsl {
            root /var/www/html;
        }

        # Error pages
        error_page 404 /index.html;
        error_page 500 502 503 504 /50x.html;
        location = /50x.html {
            root /var/www/html;
        }
    }
}

# RTMP configuration for receiving streams
rtmp {
    server {
        listen 1935;
        chunk_size 4096;
        allow publish all;
        allow play all;
        
        # Timeout settings
        ping 30s;
        ping_timeout 15s;
        max_streams 1000;
        
        application live {
            live on;
            
            # Security
            allow publish all;
            deny publish all;
            allow publish 127.0.0.1;
            allow publish 192.168.0.0/16;
            allow publish 10.0.0.0/8;
            allow publish 172.16.0.0/12;
            
            # Stream processing
            exec_options on;
            respawn on;
            respawn_timeout 5s;
            
            # Webhook notifications to our API
            on_publish http://127.0.0.1:3001/api/streams/publish;
            on_publish_done http://127.0.0.1:3001/api/streams/unpublish;
            
            # Play from this application
            allow play all;
            
            # Optional: Record streams
            record all;
            record_path /var/www/html/streams/recordings;
            record_unique on;
            record_suffix .flv;
            record_append on;
            
            # Drop idle publisher connections
            drop_idle_publisher 10s;
            
            # Sync audio and video streams
            sync 300ms;
            
            # Wait for key frame before starting playback
            wait_key on;
            wait_video on;
            
            # Interleave audio and video packets
            interleave on;
            
            # Buffer settings
            publish_notify on;
            play_restart on;
            
            # Stream metadata
            meta copy;
        }
    }
}
EOF

    print_info "Nginx configuration updated"
}

fix_systemd_service() {
    print_step "Fixing systemd service configuration..."
    
    # Remove old service file
    rm -f /etc/systemd/system/nginx.service
    
    # Create corrected systemd service file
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
TimeoutStartSec=60
TimeoutStopSec=60

[Install]
WantedBy=multi-user.target
EOF

    # Reload systemd daemon
    systemctl daemon-reload
    
    print_info "Systemd service configuration fixed"
}

create_nginx_symlink() {
    print_step "Creating nginx binary symlink..."
    
    # Find nginx binary location
    NGINX_BIN=""
    if [[ -f /usr/local/nginx/sbin/nginx ]]; then
        NGINX_BIN="/usr/local/nginx/sbin/nginx"
    elif [[ -f /usr/sbin/nginx ]]; then
        NGINX_BIN="/usr/sbin/nginx"
    elif [[ -f /usr/bin/nginx ]]; then
        NGINX_BIN="/usr/bin/nginx"
    fi
    
    if [[ -n "$NGINX_BIN" ]]; then
        # Create symlink to /usr/bin/nginx if it doesn't exist
        if [[ ! -f /usr/bin/nginx ]]; then
            ln -sf "$NGINX_BIN" /usr/bin/nginx
        fi
        print_info "Nginx binary symlink created: $NGINX_BIN -> /usr/bin/nginx"
    else
        print_error "Nginx binary not found!"
        exit 1
    fi
}

test_nginx_config() {
    print_step "Testing nginx configuration..."
    
    nginx -t
    if [[ $? -eq 0 ]]; then
        print_info "Nginx configuration test passed"
    else
        print_error "Nginx configuration test failed"
        exit 1
    fi
}

start_nginx_service() {
    print_step "Starting nginx service..."
    
    # Enable service
    systemctl enable nginx
    
    # Start service
    systemctl start nginx
    
    # Check status
    sleep 3
    if systemctl is-active --quiet nginx; then
        print_info "Nginx service started successfully"
        systemctl status nginx --no-pager -l
    else
        print_error "Failed to start nginx service"
        systemctl status nginx --no-pager -l
        exit 1
    fi
}

create_stream_directories() {
    print_step "Creating stream directories..."
    
    # Create stream directories
    mkdir -p /var/www/html/streams/{hls,dash,recordings}
    
    # Create web root if it doesn't exist
    mkdir -p /var/www/html
    
    # Set permissions
    chown -R www-data:www-data /var/www/html 2>/dev/null || chown -R nginx:nginx /var/www/html 2>/dev/null || true
    chmod -R 755 /var/www/html
    
    print_info "Stream directories created"
}

create_nginx_management_scripts() {
    print_step "Creating nginx management scripts..."
    
    # Nginx restart script
    cat > /usr/local/bin/nginx-restart << 'EOF'
#!/bin/bash
echo "Restarting nginx..."
systemctl restart nginx
systemctl status nginx --no-pager -l
EOF
    
    # Nginx reload script
    cat > /usr/local/bin/nginx-reload << 'EOF'
#!/bin/bash
echo "Reloading nginx configuration..."
nginx -t && systemctl reload nginx
systemctl status nginx --no-pager -l
EOF
    
    # Nginx status script
    cat > /usr/local/bin/nginx-status << 'EOF'
#!/bin/bash
echo "=== Nginx Service Status ==="
systemctl status nginx --no-pager -l
echo
echo "=== Nginx Process Information ==="
ps aux | grep nginx
echo
echo "=== Nginx Configuration Test ==="
nginx -t
EOF
    
    # Make scripts executable
    chmod +x /usr/local/bin/nginx-*
    
    print_info "Nginx management scripts created"
}

display_completion() {
    print_step "Nginx fix completed successfully!"
    
    echo -e "${GREEN}"
    echo "=================================================="
    echo "    Nginx Configuration Fixed"
    echo "=================================================="
    echo -e "${NC}"
    
    echo -e "${BLUE}Services Status:${NC}"
    systemctl status nginx --no-pager -l
    
    echo -e "\n${BLUE}Management Commands:${NC}"
    echo "Restart nginx: nginx-restart"
    echo "Reload config: nginx-reload"
    echo "Check status: nginx-status"
    echo "Test config: nginx -t"
    
    echo -e "\n${BLUE}Stream Endpoints:${NC}"
    echo "HLS: http://your-server/streams/hls/{stream_key}/playlist.m3u8"
    echo "DASH: http://your-server/streams/dash/{stream_key}/manifest.mpd"
    echo "RTMP: rtmp://your-server:1935/live/{stream_key}"
    
    echo -e "\n${BLUE}Log Files:${NC}"
    echo "Error log: /var/log/nginx/error.log"
    echo "Access log: /var/log/nginx/access.log"
}

# Main execution
print_step "Starting nginx fix process..."

check_root
stop_nginx_services
fix_nginx_directories
create_nginx_symlink
update_nginx_config
fix_systemd_service
test_nginx_config
create_stream_directories
start_nginx_service
create_nginx_management_scripts
display_completion

print_step "Nginx has been fixed and is now running properly!"
