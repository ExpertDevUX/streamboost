
export interface RTMPStream {
  url: string;
  streamKey: string;
  status: 'connecting' | 'live' | 'offline' | 'error';
}

export interface ConversionSettings {
  enableHLS: boolean;
  enableDASH: boolean;
  hlsSegmentDuration: number;
  dashSegmentDuration: number;
  bitrates: number[];
  resolutions: { width: number; height: number; name: string }[];
  audioCodec: 'aac' | 'mp3';
  videoCodec: 'h264' | 'h265';
}

import { DatabaseService } from './databaseService';

export class StreamingService {
  private static instance: StreamingService;
  private activeStreams: Map<string, RTMPStream> = new Map();
  private conversionProcesses: Map<string, NodeJS.Timeout> = new Map();
  private dbService: DatabaseService;

  static getInstance(): StreamingService {
    if (!StreamingService.instance) {
      StreamingService.instance = new StreamingService();
    }
    return StreamingService.instance;
  }

  constructor() {
    this.dbService = DatabaseService.getInstance();
    this.dbService.connect().catch(console.error);
  }

  // Simulate RTMP stream detection
  async detectRTMPStream(rtmpUrl: string, streamKey: string): Promise<boolean> {
    try {
      // In a real implementation, this would check if the RTMP stream is active
      // For now, we'll simulate the detection
      console.log(`Detecting RTMP stream: ${rtmpUrl}/${streamKey}`);
      
      // Simulate network check
      await new Promise(resolve => setTimeout(resolve, 1000));
      
      return Math.random() > 0.2; // 80% success rate for demo
    } catch (error) {
      console.error('RTMP detection failed:', error);
      return false;
    }
  }

  // Generate FFmpeg command for RTMP to HLS/DASH conversion
  generateFFmpegCommand(
    inputRTMP: string,
    outputDir: string,
    settings: ConversionSettings
  ): string {
    const commands: string[] = [];
    
    // Base FFmpeg command
    commands.push(`ffmpeg -i "${inputRTMP}"`);
    
    // Video encoding settings
    commands.push(`-c:v ${settings.videoCodec}`);
    commands.push(`-c:a ${settings.audioCodec}`);
    
    // Multiple bitrate outputs
    const videoMaps: string[] = [];
    const audioMaps: string[] = [];
    
    settings.bitrates.forEach((bitrate, index) => {
      const resolution = settings.resolutions[index] || settings.resolutions[0];
      commands.push(`-map 0:v -map 0:a`);
      commands.push(`-s:v:${index} ${resolution.width}x${resolution.height}`);
      commands.push(`-b:v:${index} ${bitrate}k`);
      commands.push(`-b:a:${index} 128k`);
      
      videoMaps.push(`v:${index}`);
      audioMaps.push(`a:${index}`);
    });
    
    // HLS output
    if (settings.enableHLS) {
      commands.push(`-f hls`);
      commands.push(`-hls_time ${settings.hlsSegmentDuration}`);
      commands.push(`-hls_playlist_type live`);
      commands.push(`-hls_flags delete_segments`);
      commands.push(`-master_pl_name master.m3u8`);
      commands.push(`-var_stream_map "${videoMaps.map((v, i) => `${v},${audioMaps[i]}`).join(' ')}"`);
      commands.push(`${outputDir}/hls/stream_%v.m3u8`);
    }
    
    // DASH output (would need separate command in real implementation)
    if (settings.enableDASH) {
      // This would typically be a separate FFmpeg process
      commands.push(`&& ffmpeg -i "${inputRTMP}"`);
      commands.push(`-c:v ${settings.videoCodec} -c:a ${settings.audioCodec}`);
      commands.push(`-f dash`);
      commands.push(`-seg_duration ${settings.dashSegmentDuration}`);
      commands.push(`-use_template 1 -use_timeline 1`);
      commands.push(`${outputDir}/dash/manifest.mpd`);
    }
    
    return commands.join(' ');
  }

  // Start conversion process via API
  async startConversion(
    streamId: string,
    rtmpUrl: string,
    streamKey: string,
    settings: ConversionSettings
  ): Promise<{ hlsUrl?: string; dashUrl?: string }> {
    try {
      const response = await fetch('/api/streams/start', {
        method: 'POST',
        headers: {
          'Content-Type': 'application/json',
        },
        body: JSON.stringify({
          streamKey,
          settings
        })
      });

      if (!response.ok) {
        const error = await response.json();
        throw new Error(error.error || 'Failed to start stream conversion');
      }

      const result = await response.json();
      
      this.activeStreams.set(streamId, {
        url: rtmpUrl,
        streamKey,
        status: 'live'
      });

      return {
        hlsUrl: result.hlsUrl,
        dashUrl: result.dashUrl
      };
    } catch (error) {
      console.error('Failed to start conversion:', error);
      throw error;
    }
  }

  // Stop conversion process via API
  async stopConversion(streamId: string): Promise<void> {
    const stream = this.activeStreams.get(streamId);
    if (!stream) return;

    try {
      const response = await fetch(`/api/streams/${stream.streamKey}/stop`, {
        method: 'POST'
      });

      if (response.ok) {
        this.activeStreams.delete(streamId);
        console.log(`Stopped conversion for stream ${streamId}`);
      }
    } catch (error) {
      console.error('Failed to stop stream:', error);
    }
  }

  // Get stream status
  getStreamStatus(streamId: string): RTMPStream | null {
    return this.activeStreams.get(streamId) || null;
  }

  // Get all active streams
  getActiveStreams(): Map<string, RTMPStream> {
    return new Map(this.activeStreams);
  }
}
