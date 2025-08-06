
const express = require('express');
const cors = require('cors');
const WebSocket = require('ws');
const ffmpeg = require('fluent-ffmpeg');
const fs = require('fs');
const path = require('path');
const { spawn } = require('child_process');

const app = express();
const PORT = 3001;
const RTMP_PORT = 1935;
const STREAM_DIR = path.join(__dirname, 'public', 'streams');
const HLS_DIR = path.join(STREAM_DIR, 'hls');
const DASH_DIR = path.join(STREAM_DIR, 'dash');
const RECORDINGS_DIR = path.join(STREAM_DIR, 'recordings');

// Ensure directories exist
const ensureDirectories = () => {
  const dirs = [
    STREAM_DIR,
    HLS_DIR,
    DASH_DIR,
    RECORDINGS_DIR
  ];
  
  dirs.forEach(dir => {
    if (!fs.existsSync(dir)) {
      fs.mkdirSync(dir, { recursive: true });
      console.log(`Created directory: ${dir}`);
    }
  });
  
  // Set proper permissions
  try {
    dirs.forEach(dir => {
      fs.chmodSync(dir, 0o755);
    });
  } catch (err) {
    console.warn('Could not set directory permissions:', err.message);
  }
};

ensureDirectories();

// CORS configuration
app.use(cors({
  origin: '*',
  methods: ['GET', 'POST', 'OPTIONS', 'DELETE'],
  allowedHeaders: ['Content-Type', 'Authorization']
}));

app.use(express.json());
app.use('/streams', express.static(path.join(STREAM_DIR)));

// WebSocket server for real-time updates
const wss = new WebSocket.Server({ port: 8080 });

// Store active streams and conversion processes
const activeStreams = new Map();
const conversionProcesses = new Map();

// Broadcast updates to connected clients
const broadcastUpdate = () => {
  const streams = Array.from(activeStreams.values());
  const message = JSON.stringify({ type: 'streams_update', streams });
  
  wss.clients.forEach(client => {
    if (client.readyState === WebSocket.OPEN) {
      client.send(message);
    }
  });
};

// Start stream conversion
const startConversion = (streamKey, settings = {}) => {
  const streamId = `stream_${Date.now()}`;
  const rtmpInput = `rtmp://0.0.0.0:${RTMP_PORT}/live/${streamKey}`;
  const hlsDir = path.join(HLS_DIR, streamKey);
  const dashDir = path.join(DASH_DIR, streamKey);
  
  // Create stream directories
  if (!fs.existsSync(hlsDir)) {
    fs.mkdirSync(hlsDir, { recursive: true });
  }
  if (!fs.existsSync(dashDir)) {
    fs.mkdirSync(dashDir, { recursive: true });
  }
  
  const processes = {};
  
  // HLS conversion
  if (settings.enableHLS !== false) {
    const hlsProcess = ffmpeg(rtmpInput)
      .videoCodec('libx264')
      .audioCodec('aac')
      .addOption('-preset', 'veryfast')
      .addOption('-tune', 'zerolatency')
      .addOption('-f', 'hls')
      .addOption('-hls_time', settings.hlsSegmentDuration || 6)
      .addOption('-hls_list_size', 10)
      .addOption('-hls_flags', 'delete_segments')
      .addOption('-hls_allow_cache', 0)
      .output(path.join(hlsDir, 'playlist.m3u8'))
      .on('start', (commandLine) => {
        console.log(`[HLS] Started conversion for ${streamKey}`);
        console.log(`[HLS] Command: ${commandLine}`);
      })
      .on('error', (err) => {
        console.error(`[HLS] Error for ${streamKey}:`, err.message);
        if (activeStreams.has(streamKey)) {
          const stream = activeStreams.get(streamKey);
          stream.status = 'error';
          stream.error = err.message;
          broadcastUpdate();
        }
      })
      .on('end', () => {
        console.log(`[HLS] Conversion ended for ${streamKey}`);
      });
    
    processes.hls = hlsProcess;
    hlsProcess.run();
  }
  
  // DASH conversion
  if (settings.enableDASH !== false) {
    const dashProcess = ffmpeg(rtmpInput)
      .videoCodec('libx264')
      .audioCodec('aac')
      .addOption('-preset', 'veryfast')
      .addOption('-tune', 'zerolatency')
      .addOption('-f', 'dash')
      .addOption('-seg_duration', settings.dashSegmentDuration || 4)
      .addOption('-use_template', 1)
      .addOption('-use_timeline', 1)
      .addOption('-adaptation_sets', 'id=0,streams=v id=1,streams=a')
      .output(path.join(dashDir, 'manifest.mpd'))
      .on('start', (commandLine) => {
        console.log(`[DASH] Started conversion for ${streamKey}`);
        console.log(`[DASH] Command: ${commandLine}`);
      })
      .on('error', (err) => {
        console.error(`[DASH] Error for ${streamKey}:`, err.message);
      })
      .on('end', () => {
        console.log(`[DASH] Conversion ended for ${streamKey}`);
      });
    
    processes.dash = dashProcess;
    dashProcess.run();
  }
  
  // Store process and stream info
  conversionProcesses.set(streamKey, processes);
  activeStreams.set(streamKey, {
    streamKey,
    streamId,
    status: 'live',
    startTime: new Date(),
    hlsUrl: `/streams/hls/${streamKey}/playlist.m3u8`,
    dashUrl: `/streams/dash/${streamKey}/manifest.mpd`,
    rtmpUrl: rtmpInput
  });
  
  broadcastUpdate();
  return { streamId, hlsUrl: `/streams/hls/${streamKey}/playlist.m3u8`, dashUrl: `/streams/dash/${streamKey}/manifest.mpd` };
};

// Stop stream conversion
const stopConversion = (streamKey) => {
  const processes = conversionProcesses.get(streamKey);
  
  if (processes) {
    if (processes.hls) {
      processes.hls.kill('SIGTERM');
    }
    if (processes.dash) {
      processes.dash.kill('SIGTERM');
    }
    conversionProcesses.delete(streamKey);
  }
  
  activeStreams.delete(streamKey);
  broadcastUpdate();
  
  console.log(`Stopped conversion for ${streamKey}`);
};

// API Routes
app.get('/api/streams', (req, res) => {
  const streams = Array.from(activeStreams.values());
  res.json(streams);
});

app.post('/api/streams/start', (req, res) => {
  const { streamKey, settings } = req.body;
  
  if (!streamKey) {
    return res.status(400).json({ error: 'Stream key is required' });
  }
  
  if (activeStreams.has(streamKey)) {
    return res.status(400).json({ error: 'Stream already active' });
  }
  
  try {
    const result = startConversion(streamKey, settings);
    res.json({ success: true, ...result });
  } catch (error) {
    res.status(500).json({ error: error.message });
  }
});

app.post('/api/streams/:streamKey/stop', (req, res) => {
  const { streamKey } = req.params;
  stopConversion(streamKey);
  res.json({ success: true });
});

app.get('/api/streams/:streamKey/status', (req, res) => {
  const { streamKey } = req.params;
  const stream = activeStreams.get(streamKey);
  
  if (!stream) {
    return res.status(404).json({ error: 'Stream not found' });
  }
  
  res.json(stream);
});

// Health check
app.get('/api/health', (req, res) => {
  res.json({ 
    status: 'ok', 
    timestamp: new Date().toISOString(),
    activeStreams: activeStreams.size,
    rtmpPort: RTMP_PORT
  });
});

// RTMP webhook endpoints (called by nginx-rtmp)
app.post('/api/streams/publish', (req, res) => {
  const streamKey = req.body.name || req.query.name;
  console.log(`[RTMP] Stream published: ${streamKey}`);
  
  if (streamKey) {
    // Auto-start conversion when RTMP stream starts
    setTimeout(() => {
      if (!activeStreams.has(streamKey)) {
        startConversion(streamKey);
      }
    }, 2000); // Wait 2 seconds for stream to stabilize
  }
  
  res.status(200).send('OK');
});

app.post('/api/streams/unpublish', (req, res) => {
  const streamKey = req.body.name || req.query.name;
  console.log(`[RTMP] Stream unpublished: ${streamKey}`);
  
  if (streamKey) {
    stopConversion(streamKey);
  }
  
  res.status(200).send('OK');
});

// Start server
app.listen(PORT, '0.0.0.0', () => {
  console.log(`[API] Server running on port ${PORT}`);
  console.log(`[WebSocket] Server running on port 8080`);
  console.log(`[RTMP] Accepting streams on port ${RTMP_PORT}`);
  console.log(`Streams will be available at:`);
  console.log(`  HLS: http://localhost:${PORT}/streams/hls/{stream_key}/playlist.m3u8`);
  console.log(`  DASH: http://localhost:${PORT}/streams/dash/{stream_key}/manifest.mpd`);
});

console.log('Streaming server started successfully!');
