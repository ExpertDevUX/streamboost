
export interface StreamRecord {
  id: string;
  name: string;
  rtmp_url: string;
  stream_key: string;
  status: 'live' | 'offline' | 'starting' | 'error';
  hls_url?: string;
  dash_url?: string;
  embed_url?: string;
  viewers: number;
  bitrate: number;
  resolution: string;
  created_at: Date;
  last_active?: Date;
  duration: number;
}

export class DatabaseService {
  private static instance: DatabaseService;
  private db: any = null;

  static getInstance(): DatabaseService {
    if (!DatabaseService.instance) {
      DatabaseService.instance = new DatabaseService();
    }
    return DatabaseService.instance;
  }

  async connect(): Promise<void> {
    if (typeof window !== 'undefined') {
      // Client-side - use localStorage for demo
      return;
    }
    
    // Server-side would use actual PostgreSQL
    const databaseUrl = process.env.DATABASE_URL;
    if (databaseUrl) {
      const { Client } = require('pg');
      this.db = new Client({ connectionString: databaseUrl });
      await this.db.connect();
      await this.initializeTables();
    }
  }

  private async initializeTables(): Promise<void> {
    if (!this.db) return;

    const createStreamsTable = `
      CREATE TABLE IF NOT EXISTS streams (
        id VARCHAR(255) PRIMARY KEY,
        name VARCHAR(255) NOT NULL,
        rtmp_url VARCHAR(255) NOT NULL,
        stream_key VARCHAR(255) NOT NULL UNIQUE,
        status VARCHAR(50) DEFAULT 'offline',
        hls_url TEXT,
        dash_url TEXT,
        embed_url TEXT,
        viewers INTEGER DEFAULT 0,
        bitrate INTEGER DEFAULT 0,
        resolution VARCHAR(50) DEFAULT '720p',
        created_at TIMESTAMP DEFAULT CURRENT_TIMESTAMP,
        last_active TIMESTAMP,
        duration INTEGER DEFAULT 0
      );
    `;

    await this.db.query(createStreamsTable);
  }

  async createStream(stream: Omit<StreamRecord, 'created_at'>): Promise<StreamRecord> {
    if (typeof window !== 'undefined') {
      // Client-side storage
      const streams = this.getLocalStreams();
      const newStream = { ...stream, created_at: new Date() };
      streams[stream.id] = newStream;
      localStorage.setItem('streams', JSON.stringify(streams));
      return newStream;
    }

    if (!this.db) throw new Error('Database not connected');

    const query = `
      INSERT INTO streams (id, name, rtmp_url, stream_key, status, hls_url, dash_url, embed_url, viewers, bitrate, resolution, duration)
      VALUES ($1, $2, $3, $4, $5, $6, $7, $8, $9, $10, $11, $12)
      RETURNING *, created_at
    `;
    
    const values = [
      stream.id, stream.name, stream.rtmp_url, stream.stream_key,
      stream.status, stream.hls_url, stream.dash_url, stream.embed_url,
      stream.viewers, stream.bitrate, stream.resolution, stream.duration
    ];

    const result = await this.db.query(query, values);
    return result.rows[0];
  }

  async updateStream(id: string, updates: Partial<StreamRecord>): Promise<StreamRecord | null> {
    if (typeof window !== 'undefined') {
      const streams = this.getLocalStreams();
      if (streams[id]) {
        streams[id] = { ...streams[id], ...updates };
        localStorage.setItem('streams', JSON.stringify(streams));
        return streams[id];
      }
      return null;
    }

    if (!this.db) throw new Error('Database not connected');

    const setClause = Object.keys(updates)
      .map((key, index) => `${key} = $${index + 2}`)
      .join(', ');
    
    const query = `
      UPDATE streams 
      SET ${setClause}, last_active = CURRENT_TIMESTAMP
      WHERE id = $1
      RETURNING *
    `;
    
    const values = [id, ...Object.values(updates)];
    const result = await this.db.query(query, values);
    return result.rows[0] || null;
  }

  async getStream(id: string): Promise<StreamRecord | null> {
    if (typeof window !== 'undefined') {
      const streams = this.getLocalStreams();
      return streams[id] || null;
    }

    if (!this.db) throw new Error('Database not connected');

    const result = await this.db.query('SELECT * FROM streams WHERE id = $1', [id]);
    return result.rows[0] || null;
  }

  async getAllStreams(): Promise<StreamRecord[]> {
    if (typeof window !== 'undefined') {
      const streams = this.getLocalStreams();
      return Object.values(streams);
    }

    if (!this.db) throw new Error('Database not connected');

    const result = await this.db.query('SELECT * FROM streams ORDER BY created_at DESC');
    return result.rows;
  }

  async deleteStream(id: string): Promise<boolean> {
    if (typeof window !== 'undefined') {
      const streams = this.getLocalStreams();
      if (streams[id]) {
        delete streams[id];
        localStorage.setItem('streams', JSON.stringify(streams));
        return true;
      }
      return false;
    }

    if (!this.db) throw new Error('Database not connected');

    const result = await this.db.query('DELETE FROM streams WHERE id = $1', [id]);
    return result.rowCount > 0;
  }

  private getLocalStreams(): Record<string, StreamRecord> {
    const stored = localStorage.getItem('streams');
    return stored ? JSON.parse(stored) : {};
  }
}
