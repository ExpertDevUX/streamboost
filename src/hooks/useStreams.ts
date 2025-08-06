import { useState, useEffect } from 'react';
import { Stream, StreamSettings } from '../types/stream';
import { DatabaseService } from '../services/databaseService';

export const useStreams = () => {
  const [streams, setStreams] = useState<Stream[]>([]);
  const [loading, setLoading] = useState(false);

  // Mock data for demonstration - This will be replaced by actual data fetching
  useEffect(() => {
    const mockStreams: Stream[] = [
      {
        id: '1',
        name: 'Gaming Live Stream',
        rtmpUrl: 'rtmp://localhost:1935/live',
        streamKey: 'abc123def456',
        status: 'live',
        hlsUrl: 'https://demo.unified-streaming.com/k8s/features/stable/video/tears-of-steel/tears-of-steel.ism/.m3u8',
        dashUrl: 'https://demo.unified-streaming.com/k8s/features/stable/video/tears-of-steel/tears-of-steel.ism/.mpd',
        embedUrl: `/embed/1`,
        viewers: 342,
        bitrate: 2500,
        resolution: '1080p',
        createdAt: new Date(Date.now() - 86400000),
        lastActive: new Date(),
        duration: 3600
      },
      {
        id: '2',
        name: 'Conference Presentation',
        rtmpUrl: 'rtmp://localhost:1935/live',
        streamKey: 'xyz789uvw123',
        status: 'offline',
        hlsUrl: 'https://demo.unified-streaming.com/k8s/features/stable/video/tears-of-steel/tears-of-steel.ism/.m3u8',
        embedUrl: `/embed/2`,
        viewers: 0,
        bitrate: 1500,
        resolution: '720p',
        createdAt: new Date(Date.now() - 172800000),
        duration: 0
      }
    ];
    setStreams(mockStreams);
  }, []);

  // Fetch streams from the database on mount
  useEffect(() => {
    const fetchStreams = async () => {
      setLoading(true);
      try {
        const dbService = DatabaseService.getInstance();
        await dbService.connect();
        const dbStreams = await dbService.getAllStreams();
        const formattedStreams: Stream[] = dbStreams.map((dbStream: any) => ({
          id: dbStream.id,
          name: dbStream.name,
          rtmpUrl: dbStream.rtmp_url,
          streamKey: dbStream.stream_key,
          status: dbStream.status as any, // Consider proper type casting or validation
          hlsUrl: dbStream.hls_url,
          dashUrl: dbStream.dash_url,
          embedUrl: dbStream.embed_url,
          viewers: dbStream.viewers,
          bitrate: dbStream.bitrate,
          resolution: dbStream.resolution,
          createdAt: new Date(dbStream.created_at),
          lastActive: dbStream.last_active ? new Date(dbStream.last_active) : undefined,
          duration: dbStream.duration
        }));
        setStreams(formattedStreams);
      } catch (error) {
        console.error('Failed to fetch streams:', error);
      } finally {
        setLoading(false);
      }
    };

    fetchStreams();
  }, []);


  const createStream = async (streamData: Partial<Stream>, settings: StreamSettings) => {
    try {
      const streamId = Date.now().toString(); // Consider a more robust ID generation strategy
      const newStream = {
        id: streamId,
        name: streamData.name || 'Untitled Stream',
        rtmp_url: streamData.rtmpUrl || 'rtmp://localhost:1935/live',
        stream_key: streamData.streamKey || `stream_${streamId}`,
        status: 'offline' as const,
        embed_url: `/embed/${streamId}`,
        viewers: 0,
        bitrate: 0,
        resolution: settings.resolutions?.[0] || '720p', // Safely access resolutions
        duration: 0,
        hls_url: settings.enableHLS ? `https://your-cdn.com/hls/${streamId}/index.m3u8` : null, // Example HLS URL
        dash_url: settings.enableDASH ? `https://your-cdn.com/dash/${streamId}/manifest.mpd` : null, // Example DASH URL
        created_at: new Date().toISOString(),
        last_active: null
      };

      const dbService = DatabaseService.getInstance();
      const dbStream = await dbService.createStream(newStream);
      const formattedStream: Stream = {
        id: dbStream.id,
        name: dbStream.name,
        rtmpUrl: dbStream.rtmp_url,
        streamKey: dbStream.stream_key,
        status: dbStream.status as any, // Proper type casting/validation needed
        hlsUrl: dbStream.hls_url,
        dashUrl: dbStream.dash_url,
        embedUrl: dbStream.embed_url,
        viewers: dbStream.viewers,
        bitrate: dbStream.bitrate,
        resolution: dbStream.resolution,
        createdAt: new Date(dbStream.created_at),
        lastActive: dbStream.last_active ? new Date(dbStream.last_active) : undefined,
        duration: dbStream.duration
      };

      setStreams(prev => [formattedStream, ...prev]);
    } catch (error) {
      console.error('Failed to create stream:', error);
      // Handle error appropriately, e.g., show a notification to the user
    }
  };

  const updateStream = (streamId: string, updates: Partial<Stream>) => {
    setStreams(prev => prev.map(stream =>
      stream.id === streamId ? { ...stream, ...updates } : stream
    ));
    // In a real app, you would also call dbService.updateStream(streamId, updates) here
  };

  const deleteStream = (streamId: string) => {
    setStreams(prev => prev.filter(stream => stream.id !== streamId));
    // In a real app, you would also call dbService.deleteStream(streamId) here
  };

  const startStream = (streamId: string) => {
    updateStream(streamId, {
      status: 'starting',
      lastActive: new Date()
    });

    // Simulate stream starting
    setTimeout(() => {
      updateStream(streamId, {
        status: 'live',
        viewers: Math.floor(Math.random() * 500) + 50,
        bitrate: 2000 + Math.floor(Math.random() * 2000)
      });
      // In a real app, you would update the stream status in the database here
    }, 2000);
  };

  const stopStream = (streamId: string) => {
    updateStream(streamId, {
      status: 'offline',
      viewers: 0,
      bitrate: 0
    });
    // In a real app, you would update the stream status in the database here
  };

  return {
    streams,
    loading,
    createStream,
    updateStream,
    deleteStream,
    startStream,
    stopStream
  };
};