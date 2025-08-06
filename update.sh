
#!/bin/bash

# Stream Portable - Complete Auto Install Script
# This script sets up the entire streaming server environment

set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

print_step() {
    echo -e "${GREEN}[INSTALL]${NC} $1"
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
    echo "   Stream Portable Auto Installer"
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
    
    print_info "Detected OS: $OS $VER"
}

update_system() {
    print_step "Updating system packages..."
    
    if [[ "$OS" == *"Ubuntu"* ]] || [[ "$OS" == *"Debian"* ]]; then
        apt update && apt upgrade -y
    elif [[ "$OS" == *"CentOS"* ]] || [[ "$OS" == *"Red Hat"* ]] || [[ "$OS" == *"Rocky"* ]]; then
        yum update -y
    fi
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
    
    # Verify installation
    node_version=$(node --version)
    npm_version=$(npm --version)
    print_info "Node.js version: $node_version"
    print_info "npm version: $npm_version"
}

install_ffmpeg() {
    print_step "Installing FFmpeg..."
    
    if [[ "$OS" == *"Ubuntu"* ]] || [[ "$OS" == *"Debian"* ]]; then
        apt install -y ffmpeg
    elif [[ "$OS" == *"CentOS"* ]] || [[ "$OS" == *"Red Hat"* ]] || [[ "$OS" == *"Rocky"* ]]; then
        # Enable EPEL repository
        yum install -y epel-release
        # Install RPM Fusion repositories
        yum localinstall -y --nogpgcheck https://download1.rpmfusion.org/free/el/rpmfusion-free-release-$(rpm -E %rhel).noarch.rpm
        yum install -y ffmpeg
    fi
    
    ffmpeg_version=$(ffmpeg -version | head -n1)
    print_info "FFmpeg installed: $ffmpeg_version"
}

install_nginx() {
    print_step "Installing and configuring Nginx..."
    
    if [[ "$OS" == *"Ubuntu"* ]] || [[ "$OS" == *"Debian"* ]]; then
        apt install -y nginx build-essential libpcre3-dev libssl-dev zlib1g-dev
    elif [[ "$OS" == *"CentOS"* ]] || [[ "$OS" == *"Red Hat"* ]] || [[ "$OS" == *"Rocky"* ]]; then
        yum install -y nginx gcc-c++ pcre-devel openssl-devel zlib-devel
    fi
    
    # Create nginx RTMP module if not present
    if ! nginx -V 2>&1 | grep -q "rtmp"; then
        print_warning "Nginx RTMP module not found. Installing from source..."
        install_nginx_rtmp
    fi
    
    # Create necessary directories
    mkdir -p /var/www/html/streams/{hls,dash,recordings}
    mkdir -p /var/log/nginx
    mkdir -p /var/run
    
    # Copy our nginx configuration
    if [[ -f nginx.conf ]]; then
        cp nginx.conf /etc/nginx/nginx.conf
        print_info "Nginx configuration updated"
    fi
    
    # Test configuration before starting
    nginx -t
    if [[ $? -ne 0 ]]; then
        print_error "Nginx configuration test failed"
        return 1
    fi
    
    # Create proper systemd service
    create_nginx_service
    
    # Start and enable nginx
    systemctl daemon-reload
    systemctl enable nginx
    systemctl start nginx
    
    if ! systemctl is-active --quiet nginx; then
        print_error "Failed to start nginx service"
        print_info "Running nginx fix script..."
        if [[ -f fix-nginx.sh ]]; then
            bash fix-nginx.sh
        fi
    fi
}

create_nginx_service() {
    print_step "Creating nginx systemd service..."
    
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
}

install_nginx_rtmp() {
    print_step "Installing Nginx with RTMP module..."
    
    # Stop existing nginx
    systemctl stop nginx || true
    
    # Install dependencies
    if [[ "$OS" == *"Ubuntu"* ]] || [[ "$OS" == *"Debian"* ]]; then
        apt install -y build-essential libpcre3 libpcre3-dev libssl-dev zlib1g-dev
    elif [[ "$OS" == *"CentOS"* ]] || [[ "$OS" == *"Red Hat"* ]] || [[ "$OS" == *"Rocky"* ]]; then
        yum groupinstall -y "Development Tools"
        yum install -y pcre-devel openssl-devel zlib-devel
    fi
    
    # Download nginx and rtmp module
    cd /tmp
    wget http://nginx.org/download/nginx-1.20.2.tar.gz
    wget https://github.com/arut/nginx-rtmp-module/archive/master.zip -O nginx-rtmp-module.zip
    
    tar -xzf nginx-1.20.2.tar.gz
    unzip nginx-rtmp-module.zip
    
    # Compile nginx with RTMP module
    cd nginx-1.20.2
    ./configure --with-http_ssl_module --add-module=../nginx-rtmp-module-master
    make && make install
    
    # Create systemd service
    cat > /etc/systemd/system/nginx.service << 'EOF'
[Unit]
Description=The NGINX HTTP and reverse proxy server
After=network.target remote-fs.target nss-lookup.target

[Service]
Type=forking
PIDFile=/run/nginx.pid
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
}

install_postgresql() {
    print_step "Installing PostgreSQL..."
    
    if [[ "$OS" == *"Ubuntu"* ]] || [[ "$OS" == *"Debian"* ]]; then
        apt install -y postgresql postgresql-contrib
    elif [[ "$OS" == *"CentOS"* ]] || [[ "$OS" == *"Red Hat"* ]] || [[ "$OS" == *"Rocky"* ]]; then
        yum install -y postgresql postgresql-server postgresql-contrib
        postgresql-setup initdb
    fi
    
    # Start and enable PostgreSQL
    systemctl start postgresql
    systemctl enable postgresql
}

setup_database() {
    print_step "Setting up streaming database..."
    
    # Run the database setup script
    if [[ -f setup-database.sh ]]; then
        bash setup-database.sh
    else
        print_warning "Database setup script not found, creating basic setup..."
        
        # Generate random password
        DB_PASSWORD=$(openssl rand -base64 32)
        
        # Create database and user
        sudo -u postgres psql << EOF
CREATE DATABASE IF NOT EXISTS streaming_db;
CREATE USER streaming_user WITH ENCRYPTED PASSWORD '$DB_PASSWORD';
GRANT ALL PRIVILEGES ON DATABASE streaming_db TO streaming_user;
ALTER USER streaming_user CREATEDB;
\q
EOF
        
        # Save configuration
        mkdir -p /etc/streaming
        cat > /etc/streaming/database.conf << EOF
DB_HOST=localhost
DB_PORT=5432
DB_NAME=streaming_db
DB_USER=streaming_user
DB_PASSWORD=$DB_PASSWORD
DATABASE_URL=postgresql://streaming_user:$DB_PASSWORD@localhost:5432/streaming_db
EOF
    fi
}

install_dependencies() {
    print_step "Installing Node.js dependencies..."
    
    # Install npm dependencies
    npm install
    
    # Fix any dependency issues
    if [[ -f fix-dependencies.sh ]]; then
        bash fix-dependencies.sh
    fi
    
    print_info "Dependencies installed successfully"
}

create_directories() {
    print_step "Creating required directories..."
    
    mkdir -p /var/www/streams/{hls,dash,recordings}
    mkdir -p /var/log/streaming
    mkdir -p /etc/streaming
    
    # Set permissions
    chown -R www-data:www-data /var/www/streams
    chmod -R 755 /var/www/streams
    
    print_info "Directories created"
}

configure_firewall() {
    print_step "Configuring firewall..."
    
    # Check if UFW is available (Ubuntu/Debian)
    if command -v ufw &> /dev/null; then
        ufw allow 80/tcp
        ufw allow 443/tcp
        ufw allow 1935/tcp  # RTMP
        ufw allow 5000/tcp  # Development server
        print_info "UFW firewall configured"
    elif command -v firewall-cmd &> /dev/null; then
        # CentOS/RHEL firewall
        firewall-cmd --permanent --add-port=80/tcp
        firewall-cmd --permanent --add-port=443/tcp
        firewall-cmd --permanent --add-port=1935/tcp
        firewall-cmd --permanent --add-port=5000/tcp
        firewall-cmd --reload
        print_info "Firewalld configured"
    else
        print_warning "No firewall detected. Please manually open ports 80, 443, 1935, and 5000"
    fi
}

setup_environment() {
    print_step "Setting up environment variables..."
    
    # Create environment file
    cat > .env << 'EOF'
# Database Configuration
DATABASE_URL=postgresql://streaming_user:password@localhost:5432/streaming_db
DB_HOST=localhost
DB_PORT=5432
DB_NAME=streaming_db
DB_USER=streaming_user

# Server Configuration
PORT=5000
NODE_ENV=production

# Streaming Configuration
RTMP_PORT=1935
HLS_PATH=/var/www/streams/hls
DASH_PATH=/var/www/streams/dash
RECORDINGS_PATH=/var/www/streams/recordings

# FFmpeg Configuration
FFMPEG_PATH=/usr/bin/ffmpeg
HLS_SEGMENT_TIME=6
DASH_SEGMENT_TIME=4
EOF

    # Load database password from config
    if [[ -f /etc/streaming/database.conf ]]; then
        source /etc/streaming/database.conf
        sed -i "s/password/$DB_PASSWORD/g" .env
    fi
    
    print_info "Environment configured"
}

build_application() {
    print_step "Building application..."
    
    # Build the React application
    npm run build
    
    print_info "Application built successfully"
}

create_systemd_service() {
    print_step "Creating systemd service..."
    
    cat > /etc/systemd/system/streaming-server.service << EOF
[Unit]
Description=Streaming Server
After=network.target postgresql.service

[Service]
Type=simple
User=www-data
WorkingDirectory=$(pwd)
Environment=NODE_ENV=production
ExecStart=/usr/bin/npm start
Restart=always
RestartSec=10

[Install]
WantedBy=multi-user.target
EOF

    systemctl daemon-reload
    systemctl enable streaming-server
    
    print_info "Systemd service created"
}

install_pm2() {
    print_step "Installing PM2 for process management..."
    
    npm install -g pm2
    
    # Create PM2 ecosystem file
    cat > ecosystem.config.js << 'EOF'
module.exports = {
  apps: [{
    name: 'streaming-server',
    script: 'npm',
    args: 'start',
    instances: 1,
    autorestart: true,
    watch: false,
    max_memory_restart: '1G',
    env: {
      NODE_ENV: 'production',
      PORT: 5000
    }
  }]
};
EOF

    print_info "PM2 installed and configured"
}

print_completion() {
    print_step "Installation completed successfully!"
    echo
    print_info "Services installed and configured:"
    print_info "- Node.js and npm"
    print_info "- FFmpeg for stream processing"
    print_info "- Nginx with RTMP module"
    print_info "- PostgreSQL database"
    print_info "- PM2 process manager"
    echo
    print_info "Next steps:"
    print_info "1. Run 'npm run dev' to start development server"
    print_info "2. Run 'bash ssl.sh' when ready to configure SSL"
    print_info "3. Access the panel at http://your-server-ip:5000"
    echo
    print_warning "Remember to:"
    print_warning "- Configure your domain DNS"
    print_warning "- Set up SSL certificates with ssl.sh"
    print_warning "- Configure your streaming software (OBS) with RTMP endpoint"
    echo
    print_info "RTMP Endpoint: rtmp://your-server-ip:1935/live"
    print_info "Stream Key: Use the key generated in the web panel"
}

# Main installation flow
main() {
    print_banner
    
    # System checks
    check_root
    detect_os
    
    # Core installations
    update_system
    install_nodejs
    install_ffmpeg
    install_nginx
    install_postgresql
    
    # Application setup
    setup_database
    install_dependencies
    create_directories
    setup_environment
    build_application
    
    # Service configuration
    create_systemd_service
    install_pm2
    configure_firewall
    
    # Completion
    print_completion
}

# Run main function
main "$@"
