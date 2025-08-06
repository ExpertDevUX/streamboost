
#!/bin/bash

# Stream Portable - Database Setup Script
# Configures PostgreSQL database for stream management

set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
BLUE='\033[0;34m'
NC='\033[0m' # No Color

print_step() {
    echo -e "${GREEN}[DB]${NC} $1"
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

install_postgresql() {
    print_step "Installing PostgreSQL..."
    
    if [[ "$OS" == *"Ubuntu"* ]] || [[ "$OS" == *"Debian"* ]]; then
        apt update
        apt install -y postgresql postgresql-contrib
    elif [[ "$OS" == *"CentOS"* ]] || [[ "$OS" == *"Red Hat"* ]] || [[ "$OS" == *"Rocky"* ]]; then
        yum install -y postgresql postgresql-server postgresql-contrib
        postgresql-setup initdb
    else
        print_error "Unsupported operating system"
        exit 1
    fi
    
    # Start and enable PostgreSQL
    systemctl start postgresql
    systemctl enable postgresql
}

create_database() {
    print_step "Creating streaming database..."
    
    # Generate random password
    DB_PASSWORD=$(openssl rand -base64 32)
    
    # Create database and user
    sudo -u postgres psql << EOF
CREATE DATABASE streaming_db;
CREATE USER streaming_user WITH ENCRYPTED PASSWORD '$DB_PASSWORD';
GRANT ALL PRIVILEGES ON DATABASE streaming_db TO streaming_user;
ALTER USER streaming_user CREATEDB;
\q
EOF

    # Create tables
    sudo -u postgres psql -d streaming_db << 'EOF'
-- Streams table
CREATE TABLE streams (
    id SERIAL PRIMARY KEY,
    stream_key VARCHAR(255) UNIQUE NOT NULL,
    stream_id VARCHAR(255) NOT NULL,
    title VARCHAR(255),
    description TEXT,
    hls_url VARCHAR(512),
    dash_url VARCHAR(512),
    thumbnail_url VARCHAR(512),
    status VARCHAR(50) DEFAULT 'offline',
    viewer_count INTEGER DEFAULT 0,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    started_at TIMESTAMP,
    ended_at TIMESTAMP
);

-- Stream statistics table
CREATE TABLE stream_stats (
    id SERIAL PRIMARY KEY,
    stream_id INTEGER REFERENCES streams(id),
    timestamp TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    viewer_count INTEGER DEFAULT 0,
    bitrate INTEGER,
    fps INTEGER,
    resolution VARCHAR(20)
);

-- Users table (for future authentication)
CREATE TABLE users (
    id SERIAL PRIMARY KEY,
    username VARCHAR(100) UNIQUE NOT NULL,
    email VARCHAR(255) UNIQUE NOT NULL,
    password_hash VARCHAR(255) NOT NULL,
    api_key VARCHAR(255) UNIQUE,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- Settings table
CREATE TABLE settings (
    id SERIAL PRIMARY KEY,
    key VARCHAR(100) UNIQUE NOT NULL,
    value TEXT,
    created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
    updated_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP
);

-- Insert default settings
INSERT INTO settings (key, value) VALUES 
('max_streams', '10'),
('default_hls_time', '6'),
('default_dash_time', '4'),
('stream_timeout', '300'),
('enable_recording', 'false');

-- Create indexes
CREATE INDEX idx_streams_status ON streams(status);
CREATE INDEX idx_streams_created_at ON streams(created_at);
CREATE INDEX idx_stream_stats_timestamp ON stream_stats(timestamp);
CREATE INDEX idx_stream_stats_stream_id ON stream_stats(stream_id);

-- Grant permissions
GRANT ALL PRIVILEGES ON ALL TABLES IN SCHEMA public TO streaming_user;
GRANT ALL PRIVILEGES ON ALL SEQUENCES IN SCHEMA public TO streaming_user;
EOF

    # Save database configuration
    cat > /etc/streaming/database.conf << EOF
DB_HOST=localhost
DB_PORT=5432
DB_NAME=streaming_db
DB_USER=streaming_user
DB_PASSWORD=$DB_PASSWORD
EOF

    chmod 600 /etc/streaming/database.conf
    
    print_step "Database created successfully!"
    print_info "Database: streaming_db"
    print_info "User: streaming_user"
    print_info "Password saved to: /etc/streaming/database.conf"
}

create_database_functions() {
    print_step "Creating database helper functions..."
    
    # Read database config
    source /etc/streaming/database.conf
    
    # Create database helper script
    cat > /usr/local/bin/streaming-db << 'EOF'
#!/bin/bash

# Load database configuration
source /etc/streaming/database.conf

# Function to execute SQL
execute_sql() {
    PGPASSWORD=$DB_PASSWORD psql -h $DB_HOST -p $DB_PORT -U $DB_USER -d $DB_NAME -c "$1"
}

# Function to backup database
backup_db() {
    local backup_file="/var/backups/streaming_db_$(date +%Y%m%d_%H%M%S).sql"
    PGPASSWORD=$DB_PASSWORD pg_dump -h $DB_HOST -p $DB_PORT -U $DB_USER $DB_NAME > "$backup_file"
    echo "Database backed up to: $backup_file"
}

# Function to restore database
restore_db() {
    local backup_file="$1"
    if [[ -f "$backup_file" ]]; then
        PGPASSWORD=$DB_PASSWORD psql -h $DB_HOST -p $DB_PORT -U $DB_USER $DB_NAME < "$backup_file"
        echo "Database restored from: $backup_file"
    else
        echo "Backup file not found: $backup_file"
        exit 1
    fi
}

# Function to show active streams
show_streams() {
    execute_sql "SELECT stream_key, title, status, viewer_count, created_at FROM streams WHERE status = 'live' ORDER BY created_at DESC;"
}

# Function to show stream statistics
show_stats() {
    local stream_key="$1"
    if [[ -z "$stream_key" ]]; then
        execute_sql "SELECT s.stream_key, s.title, COUNT(st.id) as stat_count, MAX(st.viewer_count) as max_viewers, AVG(st.bitrate) as avg_bitrate FROM streams s LEFT JOIN stream_stats st ON s.id = st.stream_id GROUP BY s.id, s.stream_key, s.title ORDER BY s.created_at DESC LIMIT 10;"
    else
        execute_sql "SELECT timestamp, viewer_count, bitrate, fps, resolution FROM stream_stats st JOIN streams s ON s.id = st.stream_id WHERE s.stream_key = '$stream_key' ORDER BY timestamp DESC LIMIT 20;"
    fi
}

# Command parsing
case "$1" in
    "backup")
        backup_db
        ;;
    "restore")
        restore_db "$2"
        ;;
    "streams")
        show_streams
        ;;
    "stats")
        show_stats "$2"
        ;;
    "sql")
        execute_sql "$2"
        ;;
    *)
        echo "Usage: streaming-db {backup|restore|streams|stats|sql}"
        echo "  backup           - Create database backup"
        echo "  restore <file>   - Restore from backup file"
        echo "  streams          - Show active streams"
        echo "  stats [key]      - Show stream statistics"
        echo "  sql \"<query>\"    - Execute custom SQL"
        exit 1
        ;;
esac
EOF

    chmod +x /usr/local/bin/streaming-db
}

update_server_for_database() {
    print_step "Adding database support to streaming server..."
    
    # Add PostgreSQL dependency to package.json template in autoinstall.sh
    sed -i 's/"chokidar": "^3.5.3"/"chokidar": "^3.5.3",\n    "pg": "^8.11.3"/' autoinstall.sh
    
    print_info "Updated autoinstall.sh with PostgreSQL dependency"
    print_info "When installing a new server, it will include database support"
}

setup_database_backup() {
    print_step "Setting up automatic database backups..."
    
    # Create backup directory
    mkdir -p /var/backups
    
    # Create backup script
    cat > /usr/local/bin/streaming-backup << 'EOF'
#!/bin/bash
source /etc/streaming/database.conf

# Create backup
backup_file="/var/backups/streaming_db_$(date +%Y%m%d_%H%M%S).sql"
PGPASSWORD=$DB_PASSWORD pg_dump -h $DB_HOST -p $DB_PORT -U $DB_USER $DB_NAME > "$backup_file"

# Compress backup
gzip "$backup_file"

# Remove backups older than 7 days
find /var/backups -name "streaming_db_*.sql.gz" -mtime +7 -delete

echo "Database backup completed: ${backup_file}.gz"
EOF

    chmod +x /usr/local/bin/streaming-backup
    
    # Add to crontab for daily backups at 2 AM
    (crontab -l 2>/dev/null; echo "0 2 * * * /usr/local/bin/streaming-backup") | crontab -
    
    print_step "Daily backups scheduled at 2:00 AM"
}

display_database_info() {
    print_step "Database setup completed successfully!"
    
    echo -e "${GREEN}"
    echo "=================================================="
    echo "    Database Configuration Complete"
    echo "=================================================="
    echo -e "${NC}"
    
    echo -e "${BLUE}Database Information:${NC}"
    echo "Database: streaming_db"
    echo "User: streaming_user"
    echo "Host: localhost"
    echo "Port: 5432"
    echo "Config file: /etc/streaming/database.conf"
    
    echo -e "\n${BLUE}Database Management Commands:${NC}"
    echo "Show active streams: streaming-db streams"
    echo "Show statistics: streaming-db stats [stream_key]"
    echo "Backup database: streaming-db backup"
    echo "Restore database: streaming-db restore <backup_file>"
    echo "Execute SQL: streaming-db sql \"<query>\""
    
    echo -e "\n${BLUE}Automatic Backups:${NC}"
    echo "Daily backups at 2:00 AM"
    echo "Backup location: /var/backups/"
    echo "Retention: 7 days"
    
    echo -e "\n${BLUE}Next Steps:${NC}"
    echo "1. Update your streaming server to use the database"
    echo "2. Test the database connection"
    echo "3. Configure stream persistence"
}

# Main execution
print_step "Setting up PostgreSQL database for streaming server..."

check_root
detect_os

# Create configuration directory
mkdir -p /etc/streaming

install_postgresql
create_database
create_database_functions
update_server_for_database
setup_database_backup
display_database_info

print_step "Database setup completed! PostgreSQL is ready for your streaming server."
