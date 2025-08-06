
#!/bin/bash

# Quick fix for nginx systemd issues

echo "=== Nginx Quick Fix ==="

# Check if running as root
if [[ $EUID -ne 0 ]]; then
    echo "Error: This script must be run as root (use sudo)"
    exit 1
fi

echo "1. Stopping nginx processes..."
systemctl stop nginx || true
pkill -f nginx || true
sleep 2

echo "2. Creating required directories..."
mkdir -p /var/run /var/log/nginx /usr/local/nginx/logs

echo "3. Fixing systemd service..."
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

echo "4. Creating nginx binary symlink..."
if [[ -f /usr/local/nginx/sbin/nginx ]]; then
    ln -sf /usr/local/nginx/sbin/nginx /usr/bin/nginx
elif [[ -f /usr/sbin/nginx ]]; then
    ln -sf /usr/sbin/nginx /usr/bin/nginx
fi

echo "5. Reloading systemd and testing..."
systemctl daemon-reload
nginx -t

if [[ $? -eq 0 ]]; then
    echo "6. Starting nginx..."
    systemctl enable nginx
    systemctl start nginx
    
    echo "=== Fix Complete ==="
    systemctl status nginx --no-pager -l
else
    echo "Error: Nginx configuration test failed"
    exit 1
fi
