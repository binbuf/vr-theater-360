// The browser owns demux, decoding, audio and the media clock. Keep the
// element off the page and upload into the same texture for both XR eyes.
window.LocalVideo = class {
  constructor(file, upload, videoTags) {
    this.error = '';
    this.closed = false;
    this.ready = false;
    this.dirty = false;
    this.shown = 0;
    this.request = 0;
    this.playResult = 0;
    this.upload = upload;
    this.ids = [0];
    const v = this.video = document.createElement('video');
    this.frames = [v];
    v.playsInline = true;
    v.preload = 'auto';
    if (!file) {
      this.error = 'Choose this video again in Files.';
      return;
    }
    this.deadline = performance.now()+20000;
    v.onerror = () => {
      this.error = v.error?.code === 2 ? 'Could not read this local file. Choose it again.' :
        'Cannot decode this video. Try H.264 MP4, VP9 WebM or the desktop player.';
    };
    const tags = videoTags(file);
    v.onloadeddata = async () => {
      this.tags = await tags;
      if (this.closed) return;
      const max = GLctx.getParameter(GLctx.MAX_TEXTURE_SIZE);
      if (!v.videoWidth || !v.videoHeight || !Number.isFinite(v.duration) || v.duration<=0) {
        this.error = 'No playable video track or duration. Try the desktop player.';
      } else if (Math.max(v.videoWidth,v.videoHeight)>max) {
        this.error = 'Video exceeds the WebGL texture limit of '+max+' pixels.';
      } else {
        this.width = v.videoWidth;
        this.height = v.videoHeight;
        this.duration = v.duration;
        this.ready = this.dirty = true;
      }
    };
    v.onseeked = () => { this.dirty = true; };
    if (v.requestVideoFrameCallback) {
      const frame = () => {
        if (this.closed) return;
        this.dirty = true;
        this.callback = v.requestVideoFrameCallback(frame);
      };
      this.callback = v.requestVideoFrameCallback(frame);
    }
    this.url = URL.createObjectURL(file);
    v.src = this.url;
  }

  play(run, volume) {
    const id = ++this.request;
    this.playResult = 0;
    window.VRPanel.playBlocked(false);
    const v = this.video;
    if (!run) {
      v.pause();
      return;
    }
    this.volume(volume);
    v.play().then(() => {
      if (id===this.request) this.playResult = 1;
    }, error => {
      if (id!==this.request) return;
      if (error.name==='NotAllowedError') this.playResult = -1;
      else this.error = 'Video playback failed. Try the desktop player.';
    });
  }

  volume(level) {
    if (level===this.level) return;
    this.level = level;
    this.video.muted = level<=0;
    this.video.volume = Math.min(1,Math.max(0,level));
  }

  seek(seconds) {
    this.ended = false;
    this.video.currentTime = Math.max(0,Math.min(seconds,this.duration));
    this.dirty = true;
  }

  get position() { return this.video.currentTime; }

  // Called only for the bounded auto-detection attempts. No full-resolution
  // readback of the WebGL texture or file copy into the WASM filesystem.
  preview() {
    const scale = Math.min(1,384/Math.max(this.width,this.height));
    const canvas = document.createElement('canvas');
    canvas.width = Math.max(1,Math.round(this.width*scale));
    canvas.height = Math.max(1,Math.round(this.height*scale));
    const ctx = canvas.getContext('2d');
    ctx.drawImage(this.video,0,0,canvas.width,canvas.height);
    return ctx.getImageData(0,0,canvas.width,canvas.height);
  }

  // Match the camera adapter's frame, clock and end statuses. Report
  // asynchronous play results separately so the core can retry on input.
  tick(id, volume) {
    const v = this.video;
    if (!this.ready && performance.now()>this.deadline)
      this.error ||= 'Opening this video timed out. Try the desktop player.';
    if (this.error) return -1;
    if (!this.ready) return 0;
    this.volume(volume);
    if (this.playResult) {
      const result = this.playResult;
      this.playResult = 0;
      if (result<0) {
        this.blocked = true;
        window.VRPanel.playBlocked(true);
      }
      return result>0 ? 4 : 5;
    }
    if (v.seeking || v.readyState<2) return 0;
    if (v.ended && !this.ended) {
      this.ended = true;
      return 3;
    }
    if (!this.dirty && (v.requestVideoFrameCallback || this.lastTime===v.currentTime)) return 2;
    if (v.videoWidth!==this.width || v.videoHeight!==this.height) {
      this.error = 'Video dimensions changed. Try the desktop player.';
      return -1;
    }
    this.ids[0] = id;
    try {
      this.upload(this.ids,this.frames);
    } catch (e) {
      this.error = e.message;
      return -1;
    }
    this.lastTime = v.currentTime;
    this.dirty = false;
    ++this.shown;
    return 1;
  }

  close() {
    if (this.closed) return;
    this.closed = true;
    if (this.blocked) window.VRPanel.playBlocked(false);
    ++this.request;
    const v = this.video;
    if (this.callback!==undefined) v.cancelVideoFrameCallback(this.callback);
    v.onloadeddata = v.onseeked = v.onerror = null;
    v.pause();
    v.removeAttribute('src');
    v.load();
    if (this.url) URL.revokeObjectURL(this.url);
  }
};
