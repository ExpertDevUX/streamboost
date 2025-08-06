
#!/bin/bash

# SSL Certificate Setup Script for Stream Portable
# This script configures SSL certificates using Let's Encrypt

set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

print_step() {
    echo -e "${GREEN}[SSL]${NC} $1"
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

print_banner() {
    echo -e "${BLUE}"
    echo "=================================="
    echo "   Stream Portable SSL Setup"
    echo "=================================="
    echo -e "${NC}"
}

check_root() {
    if [[ $EUID -ne 0 ]]; then
        print_error "This script must be run as root (use sudo)"
        exit 1
    fi
}

detect_os() {
    if [[ -f /etc/os-release ]]; then
        . /etc/os-release
        OS=$NAME
        VER=$VERSION_ID
    else
        print_error "Cannot detect operating system"
        exit 1
    fi
}

get_domain() {
    if [[ -z "$DOMAIN" ]]; then
        echo -n "Enter your domain name (e.g., streaming.example.com): "
        read DOMAIN
    fi
    
    if [[ -z "$DOMAIN" ]]; then
        print_error "Domain name is required"
        exit 1
    fi
    
    print_info "Domain: $DOMAIN"
}

get_email() {
    if [[ -z "$EMAIL" ]]; then
        echo -n "Enter your email for Let's Encrypt: "
        read EMAIL
    fi
    
    if [[ -z "$EMAIL" ]]; then
        print_error "Email is required for Let's Encrypt"
        exit 1
    fi
    
    print_info "Email: $EMAIL"
}

install_certbot() {
    print_step "Installing Certbot..."
    
    if [[ "$OS" == *"Ubuntu"* ]] || [[ "$OS" == *"Debian"* ]]; then
        apt update
        apt install -y certbot python3-certbot-nginx
    elif [[ "$OS" == *"CentOS"* ]] || [[ "$OS" == *"Red Hat"* ]] || [[ "$OS" == *"Rocky"* ]]; then
        yum install -y certbot python3-certbot-nginx
    fi
}

configure_nginx_http() {
    print_step "Configuring Nginx for HTTP validation..."
    
    # Create temporary HTTP configuration
    cat > /etc/nginx/sites-available/streaming-http << EOF
server {
    listen 80;
    server_name $DOMAIN;
    
    location /.well-known/acme-challenge/ {
        root /var/www/html;
    }
    
    location / {
        return 301 https://\$server_name\$request_uri;
    }
}
EOF

    # Enable the site
    ln -sf /etc/nginx/sites-available/streaming-http /etc/nginx/sites-enabled/
    nginx -t && systemctl reload nginx
}

obtain_certificate() {
    print_step "Obtaining SSL certificate..."
    
    certbot certonly \
        --nginx \
        --non-interactive \
        --agree-tos \
        --email "$EMAIL" \
        -d "$DOMAIN"
}

configure_nginx_https() {
    print_step "Configuring Nginx with SSL..."
    
    # Backup existing config
    cp /etc/nginx/nginx.conf /etc/nginx/nginx.conf.backup
    
    # Create new SSL configuration
    cat > /etc/nginx/sites-available/streaming-ssl << EOF
# HTTP redirect to HTTPS
server {
    listen 80;
    server_name $DOMAIN;
    return 301 https://\$server_name\$request_uri;
}

# HTTPS server
server {
    listen 443 ssl http2;
    server_name $DOMAIN;
    
    # SSL configuration
    ssl_certificate /etc/letsencrypt/live/$DOMAIN/fullchain.pem;
    ssl_certificate_key /etc/letsencrypt/live/$DOMAIN/privkey.pem;
    
    # SSL security settings
    ssl_protocols TLSv1.2 TLSv1.3;
    ssl_ciphers HIGH:!aNULL:!MD5;
    ssl_prefer_server_ciphers on;
    ssl_session_cache shared:SSL:10m;
    ssl_session_timeout 10m;
    
    # Security headers
    add_header Strict-Transport-Security "max-age=31536000; includeSubDomains" always;
    add_header X-Content-Type-Options nosniff;
    add_header X-Frame-Options SAMEORIGIN;
    add_header X-XSS-Protection "1; mode=block";
    
    # CORS headers for streaming
    add_header Access-Control-Allow-Origin * always;
    add_header Access-Control-Allow-Methods 'GET, POST, OPTIONS, PUT, DELETE' always;
    add_header Access-Control-Allow-Headers 'DNT,User-Agent,X-Requested-With,If-Modified-Since,Cache-Control,Content-Type,Range,Authorization' always;
    add_header Access-Control-Expose-Headers 'Content-Length,Content-Range' always;
    
    # Frontend application
    location / {
        root /var/www/html;
        try_files \$uri \$uri/ /index.html;
    }
    
    # API endpoints
    location /api/ {
        proxy_pass http://127.0.0.1:3001;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection 'upgrade';
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
        proxy_cache_bypass \$http_upgrade;
    }
    
    # WebSocket
    location /ws/ {
        proxy_pass http://127.0.0.1:8080;
        proxy_http_version 1.1;
        proxy_set_header Upgrade \$http_upgrade;
        proxy_set_header Connection "upgrade";
        proxy_set_header Host \$host;
        proxy_set_header X-Real-IP \$remote_addr;
        proxy_set_header X-Forwarded-For \$proxy_add_x_forwarded_for;
        proxy_set_header X-Forwarded-Proto \$scheme;
    }
    
    # HLS streams
    location /streams/hls/ {
        alias /var/www/html/streams/hls/;
        add_header Cache-Control 'no-cache, no-store, must-revalidate';
        add_header Access-Control-Allow-Origin * always;
        
        location ~* \.m3u8\$ {
            add_header Content-Type 'application/vnd.apple.mpegurl; charset=utf-8';
            expires -1;
        }
        
        location ~* \.ts\$ {
            add_header Content-Type 'video/mp2t';
            add_header Cache-Control 'max-age=10';
        }
    }
    
    # DASH streams
    location /streams/dash/ {
        alias /var/www/html/streams/dash/;
        add_header Cache-Control 'no-cache, no-store, must-revalidate';
        add_header Access-Control-Allow-Origin * always;
        
        location ~* \.mpd\$ {
            add_header Content-Type 'application/dash+xml; charset=utf-8';
            expires -1;
        }
        
        location ~* \.m4s\$ {
            add_header Content-Type 'video/iso.segment';
        }
    }
}
EOF

    # Enable the SSL site
    ln -sf /etc/nginx/sites-available/streaming-ssl /etc/nginx/sites-enabled/
    rm -f /etc/nginx/sites-enabled/streaming-http
    
    # Test and reload nginx
    nginx -t && systemctl reload nginx
}

setup_auto_renewal() {
    print_step "Setting up certificate auto-renewal..."
    
    # Create renewal script
    cat > /usr/local/bin/renew-ssl.sh << 'EOF'
#!/bin/bash
certbot renew --quiet
if [ $? -eq 0 ]; then
    systemctl reload nginx
fi
EOF

    chmod +x /usr/local/bin/renew-ssl.sh
    
    # Add cron job for auto-renewal
    (crontab -l 2>/dev/null; echo "0 3 * * * /usr/local/bin/renew-ssl.sh") | crontab -
    
    print_info "Auto-renewal configured (runs daily at 3 AM)"
}

test_ssl() {
    print_step "Testing SSL configuration..."
    
    # Test HTTPS connection
    if curl -s --head "https://$DOMAIN" | head -n 1 | grep -q "200 OK"; then
        print_info "SSL is working correctly"
    else
        print_warning "SSL test failed - please check configuration"
    fi
}

print_completion() {
    print_step "SSL setup completed successfully!"
    echo
    print_info "Your streaming server is now accessible via HTTPS:"
    print_info "  Web Interface: https://$DOMAIN"
    print_info "  API Endpoint: https://$DOMAIN/api"
    print_info "  HLS Streams: https://$DOMAIN/streams/hls/{stream_key}/playlist.m3u8"
    print_info "  DASH Streams: https://$DOMAIN/streams/dash/{stream_key}/manifest.mpd"
    echo
    print_info "RTMP endpoint (still uses standard port):"
    print_info "  RTMP URL: rtmp://$DOMAIN:1935/live"
    echo
    print_info "Certificate will auto-renew via cron job"
    print_warning "Make sure your domain DNS points to this server's IP"
}

# Main SSL setup flow
main() {
    print_banner
    
    check_root
    detect_os
    get_domain
    get_email
    
    install_certbot
    configure_nginx_http
    obtain_certificate
    configure_nginx_https
    setup_auto_renewal
    test_ssl
    
    print_completion
}

# Run main function
main "$@"
