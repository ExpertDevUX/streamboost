import React, { useEffect, useRef, useState } from 'react';
import { Play, Pause, Volume2, VolumeX, Maximize, Settings } from 'lucide-react';

interface StreamPlayerProps {
  hlsUrl?: string;
  dashUrl?: string;
  poster?: string;
  autoplay?: boolean;
  controls?: boolean;
  className?: string;
}

export const StreamPlayer: React.FC<StreamPlayerProps> = ({
  hlsUrl,
  dashUrl,
  poster,
  autoplay = false,
  controls = true,
  className = ''
}) => {
  const videoRef = useRef<HTMLVideoElement>(null);
  const [isPlaying, setIsPlaying] = useState(autoplay);
  const [isMuted, setIsMuted] = useState(false);
  const [volume, setVolume] = useState(1);
  const [currentTime, setCurrentTime] = useState(0);
  const [duration, setDuration] = useState(0);
  const [showControls, setShowControls] = useState(true);
  const [quality, setQuality] = useState('auto');
  const [isLoading, setIsLoading] = useState(true);
  const [hasError, setHasError] = useState(false);
  const [hlsInstance, setHlsInstance] = useState<any>(null);
  const [dashPlayer, setDashPlayer] = useState<any>(null);

  useEffect(() => {
    const video = videoRef.current;
    if (!video) return;

    const loadStream = async () => {
      setIsLoading(true);
      setHasError(false);

      try {
        if (hlsUrl) {
          // Try HLS first
          if (video.canPlayType('application/vnd.apple.mpegurl')) {
            // Native HLS support (Safari)
            video.src = hlsUrl;
            video.addEventListener('loadedmetadata', () => {
              setDuration(video.duration);
              setIsLoading(false);
              if (autoplay) {
                video.play().catch(console.error);
              }
            });
            video.addEventListener('error', () => {
              setHasError(true);
              setIsLoading(false);
            });
          } else {
            // Use HLS.js for other browsers
            const { default: Hls } = await import('hls.js');

            if (Hls.isSupported()) {
              const hls = new Hls({
                enableWorker: true,
                lowLatencyMode: true,
                backBufferLength: 90
              });

              hls.loadSource(hlsUrl);
              hls.attachMedia(video);

              hls.on(Hls.Events.MANIFEST_PARSED, () => {
                setDuration(video.duration);
                setIsLoading(false);
                if (autoplay) {
                  video.play().catch(console.error);
                }
              });

              hls.on(Hls.Events.ERROR, (event, data) => {
                console.error('HLS Error:', data);
                if (data.fatal) {
                  setHasError(true);
                  setIsLoading(false);
                }
              });

              setHlsInstance(hls);
            } else {
              setHasError(true);
              setIsLoading(false);
            }
          }
        }
        // Try DASH if HLS fails or is not available
        else if (dashUrl) {
          const { MediaPlayer } = await import('dashjs');
          const player = MediaPlayer().create();

          player.initialize(video, dashUrl, autoplay);

          player.on('streamInitialized', () => {
            setDuration(video.duration);
            setIsLoading(false);
          });

          player.on('error', (e: any) => {
            console.error('DASH Error:', e);
            setHasError(true);
            setIsLoading(false);
          });

          setDashPlayer(player);
        } else {
          setHasError(true);
          setIsLoading(false);
        }
      } catch (err) {
        console.error('Stream loading error:', err);
        setHasError(true);
        setIsLoading(false);
      }
    };

    loadStream();

    // Cleanup
    return () => {
      if (hlsInstance) {
        hlsInstance.destroy();
      }
      if (dashPlayer) {
        dashPlayer.reset();
      }
    };
  }, [hlsUrl, dashUrl, autoplay]);

  useEffect(() => {
    const video = videoRef.current;
    if (!video || isLoading || hasError) return;

    const updateTime = () => setCurrentTime(video.currentTime);
    const updateDuration = () => setDuration(video.duration);
    const updatePlayState = () => setIsPlaying(!video.paused);
    const handleVolumeChange = () => {
      if (video.muted) {
        setIsMuted(true);
        setVolume(0);
      } else {
        setIsMuted(false);
        setVolume(video.volume);
      }
    };

    video.addEventListener('timeupdate', updateTime);
    video.addEventListener('durationchange', updateDuration);
    video.addEventListener('play', updatePlayState);
    video.addEventListener('pause', updatePlayState);
    video.addEventListener('volumechange', handleVolumeChange);

    // Ensure initial state is set if autoplay is true
    if (autoplay && !isPlaying) {
      video.play().catch(e => console.error("Autoplay failed:", e));
    }

    return () => {
      video.removeEventListener('timeupdate', updateTime);
      video.removeEventListener('durationchange', updateDuration);
      video.removeEventListener('play', updatePlayState);
      video.removeEventListener('pause', updatePlayState);
      video.removeEventListener('volumechange', handleVolumeChange);
    };
  }, [isLoading, hasError, autoplay, isPlaying]);

  const togglePlay = () => {
    const video = videoRef.current;
    if (!video) return;

    if (isPlaying) {
      video.pause();
    } else {
      video.play().catch(e => console.error("Play failed:", e));
    }
  };

  const toggleMute = () => {
    const video = videoRef.current;
    if (!video) return;

    video.muted = !video.muted;
    setIsMuted(video.muted);
    if (video.muted) {
      setVolume(0);
    } else {
      setVolume(video.volume);
    }
  };

  const handleVolumeChange = (e: React.ChangeEvent<HTMLInputElement>) => {
    const video = videoRef.current;
    if (!video) return;

    const newVolume = parseFloat(e.target.value);
    video.volume = newVolume;
    setVolume(newVolume);
    setIsMuted(newVolume === 0);
    if (newVolume === 0) {
      video.muted = true;
    } else if (video.muted) {
      video.muted = false;
    }
  };

  const handleSeek = (e: React.ChangeEvent<HTMLInputElement>) => {
    const video = videoRef.current;
    if (!video) return;

    const newTime = parseFloat(e.target.value);
    video.currentTime = newTime;
    setCurrentTime(newTime);
  };

  const toggleFullscreen = () => {
    const video = videoRef.current;
    if (!video) return;

    if (document.fullscreenElement) {
      document.exitFullscreen();
    } else {
      video.requestFullscreen();
    }
  };

  const formatTime = (time: number) => {
    if (isNaN(time)) return '0:00';
    const minutes = Math.floor(time / 60);
    const seconds = Math.floor(time % 60);
    return `${minutes}:${seconds.toString().padStart(2, '0')}`;
  };

  return (
    <div
      className={`relative bg-black rounded-lg overflow-hidden group ${className}`}
      onMouseEnter={() => setShowControls(true)}
      onMouseLeave={() => setShowControls(false)}
    >
      <video
        ref={videoRef}
        className="w-full h-full object-contain"
        poster={poster}
        playsInline
        preload="metadata"
        controls={false}
        muted={isMuted}
      />

      {/* Loading overlay */}
      {isLoading && (
        <div className="absolute inset-0 bg-black/50 flex items-center justify-center">
          <div className="text-white text-center">
            <div className="animate-spin rounded-full h-8 w-8 border-b-2 border-white mx-auto mb-2"></div>
            <div className="text-sm">Loading stream...</div>
          </div>
        </div>
      )}

      {/* Error overlay */}
      {hasError && (
        <div className="absolute inset-0 bg-black/50 flex items-center justify-center">
          <div className="text-white text-center">
            <div className="text-lg mb-2">Stream unavailable</div>
            <div className="text-sm opacity-75">Please check the stream URL</div>
          </div>
        </div>
      )}

      {/* Live indicator */}
      {!hasError && (
        <div className="absolute top-4 left-4 bg-red-500 text-white px-2 py-1 rounded text-sm font-semibold">
          LIVE
        </div>
      )}

      {/* Controls overlay */}
      {controls && !isLoading && !hasError && (
        <div className={`absolute bottom-0 left-0 right-0 bg-gradient-to-t from-black/80 to-transparent p-4 transition-opacity duration-300 ${
          showControls ? 'opacity-100' : 'opacity-0'
        }`}>
          {/* Progress bar */}
          <div className="mb-3">
            <input
              type="range"
              min={0}
              max={duration || 0}
              value={currentTime}
              onChange={handleSeek}
              className="w-full h-1 bg-gray-600 rounded-lg appearance-none cursor-pointer slider"
            />
          </div>

          <div className="flex items-center justify-between">
            <div className="flex items-center space-x-4">
              <button
                onClick={togglePlay}
                className="text-white hover:text-blue-400 transition-colors"
              >
                {isPlaying ? <Pause size={24} /> : <Play size={24} />}
              </button>

              <div className="flex items-center space-x-2">
                <button
                  onClick={toggleMute}
                  className="text-white hover:text-blue-400 transition-colors"
                >
                  {isMuted ? <VolumeX size={20} /> : <Volume2 size={20} />}
                </button>
                <input
                  type="range"
                  min={0}
                  max={1}
                  step={0.01}
                  value={isMuted ? 0 : volume}
                  onChange={handleVolumeChange}
                  className="w-20 h-1 bg-gray-600 rounded-lg appearance-none cursor-pointer"
                />
              </div>

              <div className="text-white text-sm">
                {formatTime(currentTime)} / {duration ? formatTime(duration) : 'LIVE'}
              </div>
            </div>

            <div className="flex items-center space-x-4">
              <select
                value={quality}
                onChange={(e) => setQuality(e.target.value)}
                className="bg-black/50 text-white border border-gray-600 rounded px-2 py-1 text-sm"
              >
                <option value="auto">Auto</option>
                <option value="1080p">1080p</option>
                <option value="720p">720p</option>
                <option value="480p">480p</option>
              </select>

              <button
                onClick={toggleFullscreen}
                className="text-white hover:text-blue-400 transition-colors"
              >
                <Maximize size={20} />
              </button>
            </div>
          </div>
        </div>
      )}
    </div>
  );
};