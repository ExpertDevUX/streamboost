
#!/bin/bash

# Stream Portable - Complete VPS Auto Installation Script
# This script installs and configures a complete RTMP-to-HLS/DASH streaming server

set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m'

print_header() {
    echo -e "${BLUE}"
    echo "=================================================="
    echo "    Stream Portable - VPS Auto Installer"
    echo "    RTMP to HLS/DASH Streaming Server Setup"
    echo "=================================================="
    echo -e "${NC}"
}

print_step() {
    echo -e "${GREEN}[STEP]${NC} $1"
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

detect_os() {
    if [[ -f /etc/os-release ]]; then
        . /etc/os-release
        OS=$NAME
        VER=$VERSION_ID
    else
        print_error "Cannot detect operating system"
        exit 1
    fi
    
    print_info "Detected OS: $OS $VER"
}

update_system() {
    print_step "Updating system packages..."
    
    if [[ "$OS" == *"Ubuntu"* ]] || [[ "$OS" == *"Debian"* ]]; then
        apt update && apt upgrade -y
        apt install -y curl wget git build-essential software-properties-common
    elif [[ "$OS" == *"CentOS"* ]] || [[ "$OS" == *"Red Hat"* ]] || [[ "$OS" == *"Rocky"* ]]; then
        yum update -y
        yum groupinstall -y "Development Tools"
        yum install -y curl wget git epel-release
    fi
}

install_nginx_rtmp() {
    print_step "Installing Nginx with RTMP module..."
    
    if [[ "$OS" == *"Ubuntu"* ]] || [[ "$OS" == *"Debian"* ]]; then
        # Install dependencies
        apt install -y build-essential libpcre3 libpcre3-dev libssl-dev zlib1g-dev librtmp-dev
        
        # Add nginx PPA for latest version
        add-apt-repository -y ppa:nginx/stable
        apt update
        
        # Try to install libnginx-mod-rtmp if available
        if apt-cache search libnginx-mod-rtmp | grep -q libnginx-mod-rtmp; then
            apt install -y nginx libnginx-mod-rtmp
        else
            # Build from source if module not available
            build_nginx_from_source
        fi
    elif [[ "$OS" == *"CentOS"* ]] || [[ "$OS" == *"Red Hat"* ]] || [[ "$OS" == *"Rocky"* ]]; then
        yum install -y nginx
        # Build RTMP module from source for CentOS/RHEL
        build_nginx_rtmp_module
    fi
    
    systemctl enable nginx
    systemctl start nginx
}

build_nginx_from_source() {
    print_info "Building Nginx with RTMP module from source..."
    
    cd /tmp
    
    # Download nginx and rtmp module
    wget http://nginx.org/download/nginx-1.20.2.tar.gz
    wget https://github.com/arut/nginx-rtmp-module/archive/master.zip -O nginx-rtmp-module.zip
    
    tar -xzf nginx-1.20.2.tar.gz
    unzip nginx-rtmp-module.zip
    
    cd nginx-1.20.2
    
    # Configure and build
    ./configure \
        --with-http_ssl_module \
        --with-http_realip_module \
        --with-http_addition_module \
        --with-http_sub_module \
        --with-http_dav_module \
        --with-http_flv_module \
        --with-http_mp4_module \
        --with-http_gunzip_module \
        --with-http_gzip_static_module \
        --with-http_random_index_module \
        --with-http_secure_link_module \
        --with-http_stub_status_module \
        --with-http_auth_request_module \
        --with-threads \
        --with-stream \
        --with-stream_ssl_module \
        --with-http_slice_module \
        --with-file-aio \
        --with-http_v2_module \
        --add-module=../nginx-rtmp-module-master
    
    make && make install
    
    # Create systemd service
    cat > /etc/systemd/system/nginx.service << 'EOF'
[Unit]
Description=The NGINX HTTP and reverse proxy server
After=network.target remote-fs.target nss-lookup.target

[Service]
Type=forking
PIDFile=/usr/local/nginx/logs/nginx.pid
ExecStartPre=/usr/local/nginx/sbin/nginx -t
ExecStart=/usr/local/nginx/sbin/nginx
ExecReload=/bin/kill -s HUP $MAINPID
KillMode=mixed
KillSignal=SIGTERM
PrivateTmp=true

[Install]
WantedBy=multi-user.target
EOF

    systemctl daemon-reload
    systemctl enable nginx
    
    # Create nginx binary symlink
    ln -sf /usr/local/nginx/sbin/nginx /usr/bin/nginx
}

install_ffmpeg() {
    print_step "Installing FFmpeg..."
    
    if [[ "$OS" == *"Ubuntu"* ]] || [[ "$OS" == *"Debian"* ]]; then
        apt install -y ffmpeg
    elif [[ "$OS" == *"CentOS"* ]] || [[ "$OS" == *"Red Hat"* ]] || [[ "$OS" == *"Rocky"* ]]; then
        # Install RPM Fusion for FFmpeg
        yum install -y https://download1.rpmfusion.org/free/el/rpmfusion-free-release-$(rpm -E %rhel).noarch.rpm
        yum install -y ffmpeg ffmpeg-devel
    fi
    
    print_info "FFmpeg version: $(ffmpeg -version | head -n1)"
}

install_nodejs() {
    print_step "Installing Node.js and npm..."
    
    # Install Node.js 18.x LTS
    if [[ "$OS" == *"Ubuntu"* ]] || [[ "$OS" == *"Debian"* ]]; then
        curl -fsSL https://deb.nodesource.com/setup_18.x | bash -
        apt install -y nodejs
    elif [[ "$OS" == *"CentOS"* ]] || [[ "$OS" == *"Red Hat"* ]] || [[ "$OS" == *"Rocky"* ]]; then
        curl -fsSL https://rpm.nodesource.com/setup_18.x | bash -
        yum install -y nodejs
    fi
    
    # Install PM2 globally
    npm install -g pm2 concurrently
    
    print_info "Node.js version: $(node --version)"
    print_info "npm version: $(npm --version)"
}

install_postgresql() {
    print_step "Installing PostgreSQL..."
    
    if [[ "$OS" == *"Ubuntu"* ]] || [[ "$OS" == *"Debian"* ]]; then
        apt install -y postgresql postgresql-contrib
    elif [[ "$OS" == *"CentOS"* ]] || [[ "$OS" == *"Red Hat"* ]] || [[ "$OS" == *"Rocky"* ]]; then
        yum install -y postgresql postgresql-server postgresql-contrib
        postgresql-setup initdb
    fi
    
    systemctl start postgresql
    systemctl enable postgresql
}

setup_directories() {
    print_step "Setting up directories..."
    
    # Create streaming directories
    mkdir -p /var/www/html/streams/{hls,dash,recordings}
    mkdir -p /var/log/streaming
    mkdir -p /opt/streaming-server
    
    # Set permissions
    chown -R www-data:www-data /var/www/html/streams 2>/dev/null || chown -R nginx:nginx /var/www/html/streams
    chmod -R 755 /var/www/html/streams
    
    print_info "Created directories"
}

configure_nginx() {
    print_step "Configuring Nginx..."
    
    # Copy our nginx configuration
    if [[ -f nginx.conf ]]; then
        cp nginx.conf /etc/nginx/nginx.conf
    elif [[ -f /usr/local/nginx/conf/nginx.conf ]]; then
        cp nginx.conf /usr/local/nginx/conf/nginx.conf
    fi
    
    # Test configuration
    nginx -t
    systemctl reload nginx
    
    print_info "Nginx configured with RTMP support"
}

setup_streaming_server() {
    print_step "Setting up streaming server..."
    
    cd /opt/streaming-server
    
    # Copy application files
    if [[ -d /tmp/stream-portable ]]; then
        cp -r /tmp/stream-portable/* .
    else
        print_warning "Application files not found, creating basic setup"
    fi
    
    # Install dependencies
    npm install
    
    # Set permissions
    chown -R www-data:www-data . 2>/dev/null || chown -R nginx:nginx .
    
    print_info "Streaming server setup completed"
}

configure_firewall() {
    print_step "Configuring firewall..."
    
    if command -v ufw &> /dev/null; then
        ufw allow 80/tcp
        ufw allow 443/tcp
        ufw allow 1935/tcp
        ufw allow 3001/tcp
        ufw allow 8080/tcp
    elif command -v firewall-cmd &> /dev/null; then
        firewall-cmd --permanent --add-port=80/tcp
        firewall-cmd --permanent --add-port=443/tcp
        firewall-cmd --permanent --add-port=1935/tcp
        firewall-cmd --permanent --add-port=3001/tcp
        firewall-cmd --permanent --add-port=8080/tcp
        firewall-cmd --reload
    fi
    
    print_info "Firewall configured"
}

create_systemd_services() {
    print_step "Creating systemd services..."
    
    # Streaming server service
    cat > /etc/systemd/system/streaming-server.service << EOF
[Unit]
Description=Streaming Server
After=network.target

[Service]
Type=simple
User=www-data
WorkingDirectory=/opt/streaming-server
ExecStart=/usr/bin/node server.js
Restart=always
RestartSec=10
Environment=NODE_ENV=production

[Install]
WantedBy=multi-user.target
EOF

    systemctl daemon-reload
    systemctl enable streaming-server
    systemctl start streaming-server
    
    print_info "Systemd services created and started"
}

display_completion() {
    print_step "Installation completed successfully!"
    
    SERVER_IP=$(curl -s ifconfig.me 2>/dev/null || hostname -I | awk '{print $1}')
    
    echo -e "${GREEN}"
    echo "=================================================="
    echo "    Stream Portable Server - Ready!"
    echo "=================================================="
    echo -e "${NC}"
    
    echo -e "${BLUE}Server Information:${NC}"
    echo "Server IP: $SERVER_IP"
    echo "RTMP URL: rtmp://$SERVER_IP:1935/live"
    echo "Web Interface: http://$SERVER_IP"
    echo "API Endpoint: http://$SERVER_IP:3001/api"
    
    echo -e "\n${BLUE}OBS Studio Configuration:${NC}"
    echo "Service: Custom"
    echo "Server: rtmp://$SERVER_IP:1935/live"
    echo "Stream Key: (any unique identifier, e.g., 'mystream123')"
    
    echo -e "\n${BLUE}Stream URLs:${NC}"
    echo "HLS: http://$SERVER_IP/streams/hls/{stream_key}/playlist.m3u8"
    echo "DASH: http://$SERVER_IP/streams/dash/{stream_key}/manifest.mpd"
    
    echo -e "\n${BLUE}Service Status:${NC}"
    systemctl status nginx --no-pager -l | head -3
    systemctl status streaming-server --no-pager -l | head -3
    
    echo -e "\n${YELLOW}Next Steps:${NC}"
    echo "1. Configure OBS with the RTMP settings above"
    echo "2. Start streaming in OBS"
    echo "3. Your stream will automatically convert to HLS/DASH"
    echo "4. Run './ssl.sh' to configure SSL certificates"
}

# Main installation process
main() {
    print_header
    
    check_root
    detect_os
    
    update_system
    install_nginx_rtmp
    install_ffmpeg
    install_nodejs
    install_postgresql
    setup_directories
    configure_nginx
    setup_streaming_server
    configure_firewall
    create_systemd_services
    
    display_completion
}

# Run main function
main "$@"
