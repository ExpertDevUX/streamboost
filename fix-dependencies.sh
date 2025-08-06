
#!/bin/bash

# Quick fix for npm dependency issues in existing installations

set -e

# Colors for output
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No Color

print_step() {
    echo -e "${GREEN}[FIX]${NC} $1"
}

print_info() {
    echo -e "${YELLOW}[INFO]${NC} $1"
}

print_error() {
    echo -e "${RED}[ERROR]${NC} $1"
}

# Check if we're in a streaming server directory
if [[ ! -f "package.json" ]]; then
    print_error "No package.json found. This script should be run in the streaming server directory."
    exit 1
fi

print_step "Fixing npm dependencies..."

# Backup original package.json
cp package.json package.json.backup

# Create updated package.json with correct dependencies
cat > package.json << 'EOF'
{
  "name": "streaming-server",
  "version": "1.0.0",
  "description": "RTMP to HLS/DASH conversion server",
  "main": "server.js",
  "scripts": {
    "start": "node server.js",
    "dev": "nodemon server.js"
  },
  "dependencies": {
    "express": "^4.18.2",
    "cors": "^2.8.5",
    "ws": "^8.13.0",
    "node-media-server": "^2.6.2",
    "fluent-ffmpeg": "^2.1.2",
    "chokidar": "^3.5.3"
  },
  "devDependencies": {
    "nodemon": "^3.0.1"
  }
}
EOF

print_step "Removing old node_modules and package-lock.json..."
rm -rf node_modules package-lock.json

print_step "Installing fixed dependencies..."
npm install

print_step "Updating server.js to use node-media-server..."

# Backup original server.js if it exists
if [[ -f "server.js" ]]; then
    cp server.js server.js.backup
fi

# Create updated server.js
cat > server.js << 'EOF'
const express = require('express');
const cors = require('cors');
const WebSocket = require('ws');
const NodeMediaServer = require('node-media-server');
const ffmpeg = require('fluent-ffmpeg');
const fs = require('fs');
const path = require('path');
const chokidar = require('chokidar');

const app = express();
const PORT = 3001;
const RTMP_PORT = 1935;
const STREAM_DIR = '/var/www/html/streams';

// Ensure directories exist
if (!fs.existsSync(STREAM_DIR)) {
    fs.mkdirSync(STREAM_DIR, { recursive: true });
}
if (!fs.existsSync(path.join(STREAM_DIR, 'hls'))) {
    fs.mkdirSync(path.join(STREAM_DIR, 'hls'), { recursive: true });
}
if (!fs.existsSync(path.join(STREAM_DIR, 'dash'))) {
    fs.mkdirSync(path.join(STREAM_DIR, 'dash'), { recursive: true });
}

// CORS middleware
app.use(cors({
    origin: '*',
    methods: ['GET', 'POST', 'OPTIONS'],
    allowedHeaders: ['Content-Type', 'Authorization']
}));

app.use(express.json());

// Store active streams
const activeStreams = new Map();

// Node Media Server configuration
const nms = new NodeMediaServer({
    rtmp: {
        port: RTMP_PORT,
        chunk_size: 60000,
        gop_cache: true,
        ping: 30,
        ping_timeout: 60
    },
    http: {
        port: 8000,
        allow_origin: '*'
    }
});

// Stream conversion function
function convertStream(streamKey) {
    const streamId = `stream_${Date.now()}`;
    const hlsPath = path.join(STREAM_DIR, 'hls', streamId);
    const dashPath = path.join(STREAM_DIR, 'dash', streamId);
    
    // Create directories
    if (!fs.existsSync(hlsPath)) {
        fs.mkdirSync(hlsPath, { recursive: true });
    }
    if (!fs.existsSync(dashPath)) {
        fs.mkdirSync(dashPath, { recursive: true });
    }
    
    const rtmpInput = `rtmp://127.0.0.1:${RTMP_PORT}/live/${streamKey}`;
    
    // HLS conversion
    const hlsCommand = ffmpeg(rtmpInput)
        .videoCodec('h264')
        .audioCodec('aac')
        .format('hls')
        .outputOptions([
            '-hls_time 6',
            '-hls_list_size 10',
            '-hls_flags delete_segments'
        ])
        .output(path.join(hlsPath, 'playlist.m3u8'));
    
    // DASH conversion  
    const dashCommand = ffmpeg(rtmpInput)
        .videoCodec('h264')
        .audioCodec('aac')
        .format('dash')
        .outputOptions([
            '-seg_duration 4',
            '-use_template 1',
            '-use_timeline 1'
        ])
        .output(path.join(dashPath, 'manifest.mpd'));
    
    // Start conversions
    hlsCommand.run();
    dashCommand.run();
    
    // Store stream info
    activeStreams.set(streamKey, {
        streamId,
        hlsPath: `/streams/hls/${streamId}/playlist.m3u8`,
        dashPath: `/streams/dash/${streamId}/manifest.mpd`,
        startTime: new Date(),
        hlsCommand,
        dashCommand
    });
    
    console.log(`Stream conversion started for ${streamKey}`);
}

// RTMP events
nms.on('preConnect', (id, args) => {
    console.log('[NodeEvent on preConnect]', `id=${id} args=${JSON.stringify(args)}`);
});

nms.on('postConnect', (id, args) => {
    console.log('[NodeEvent on postConnect]', `id=${id} args=${JSON.stringify(args)}`);
});

nms.on('doneConnect', (id, args) => {
    console.log('[NodeEvent on doneConnect]', `id=${id} args=${JSON.stringify(args)}`);
});

nms.on('prePublish', (id, StreamPath, args) => {
    console.log('[NodeEvent on prePublish]', `id=${id} StreamPath=${StreamPath} args=${JSON.stringify(args)}`);
    
    // Extract stream key from path
    const streamKey = StreamPath.split('/').pop();
    
    // Start conversion after a short delay
    setTimeout(() => {
        convertStream(streamKey);
    }, 3000);
});

nms.on('postPublish', (id, StreamPath, args) => {
    console.log('[NodeEvent on postPublish]', `id=${id} StreamPath=${StreamPath} args=${JSON.stringify(args)}`);
});

nms.on('donePublish', (id, StreamPath, args) => {
    console.log('[NodeEvent on donePublish]', `id=${id} StreamPath=${StreamPath} args=${JSON.stringify(args)}`);
    
    const streamKey = StreamPath.split('/').pop();
    const streamInfo = activeStreams.get(streamKey);
    
    if (streamInfo) {
        // Stop FFmpeg processes
        if (streamInfo.hlsCommand) streamInfo.hlsCommand.kill();
        if (streamInfo.dashCommand) streamInfo.dashCommand.kill();
        
        activeStreams.delete(streamKey);
        console.log(`Stream ${streamKey} stopped`);
    }
});

// API Routes
app.get('/api/streams', (req, res) => {
    const streams = Array.from(activeStreams.entries()).map(([key, info]) => ({
        streamKey: key,
        streamId: info.streamId,
        hlsUrl: `http://${req.get('host')}${info.hlsPath}`,
        dashUrl: `http://${req.get('host')}${info.dashPath}`,
        startTime: info.startTime
    }));
    
    res.json(streams);
});

app.get('/api/health', (req, res) => {
    res.json({ 
        status: 'healthy', 
        activeStreams: activeStreams.size,
        timestamp: new Date().toISOString()
    });
});

app.post('/api/streams/:streamKey/stop', (req, res) => {
    const { streamKey } = req.params;
    const streamInfo = activeStreams.get(streamKey);
    
    if (streamInfo) {
        if (streamInfo.hlsCommand) streamInfo.hlsCommand.kill();
        if (streamInfo.dashCommand) streamInfo.dashCommand.kill();
        activeStreams.delete(streamKey);
        res.json({ message: `Stream ${streamKey} stopped` });
    } else {
        res.status(404).json({ error: 'Stream not found' });
    }
});

// WebSocket for real-time updates
const wss = new WebSocket.Server({ port: 8080 });

wss.on('connection', (ws) => {
    console.log('WebSocket client connected');
    
    // Send current streams
    const streams = Array.from(activeStreams.keys());
    ws.send(JSON.stringify({ type: 'streams', data: streams }));
    
    ws.on('close', () => {
        console.log('WebSocket client disconnected');
    });
});

// Start servers
app.listen(PORT, '0.0.0.0', () => {
    console.log(`Streaming API server running on port ${PORT}`);
});

nms.run();
console.log(`RTMP server running on port ${RTMP_PORT}`);
EOF

print_step "Dependencies fixed successfully!"
print_info "Changes made:"
echo "  - Replaced node-rtmp-server with node-media-server"
echo "  - Updated server.js to use the correct package"
echo "  - Backed up original files (.backup)"
print_info "You can now run: npm start"

chmod +x fix-dependencies.sh
