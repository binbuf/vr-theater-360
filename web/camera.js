// Loaded by JavaScriptBridge in the Godot 4.8 export's local JS scope.
// Only this adapter accesses Emscripten's WebGL texture table. Godot owns
// the ImageTextures, and remains responsible for their lifetime and draw.
window.createCameraAdapter = function (Module) {
  const files = new Map();
  const frameTime = 1001 / 30000;
  const audioTime = 1024 / 48000;

  function check(ok, message) {
    if (!ok) throw new Error(message);
  }

  async function read(file, start, end) {
    check(Number.isSafeInteger(start) && Number.isSafeInteger(end) &&
      start >= 0 && end > start && end <= file.size && end-start <= 128*1024*1024,
      'Invalid camera file range.');
    const bytes = new Uint8Array(await file.slice(start,end).arrayBuffer());
    check(bytes.length === end-start, 'The selected recording changed. Choose it again.');
    return bytes;
  }

  async function movieBox(file, limit) {
    let offset = 0;
    for (let n=0; n<128 && offset+16<=file.size; ++n) {
      const header = new DataView((await read(file,offset,offset+16)).buffer);
      const wide = header.getUint32(0) === 1;
      const size = wide ? Number(header.getBigUint64(8)) : header.getUint32(0);
      const skip = wide ? 16 : 8;
      if (size < skip || size > file.size-offset) break;
      if (header.getUint32(4) === 0x6d6f6f76) { // moov
        check(size <= limit, 'Movie index is too large.');
        return read(file,offset+skip,offset+size);
      }
      offset += size; // skip mdat, including extended 64-bit lengths
    }
    throw new Error('Missing camera index. Choose an original X4 or MAX recording.');
  }

  async function index(file, max) {
    const data = Module.cameraIndex(await movieBox(file,64*1024*1024),max,file.size);
    check(!data.error,data.error);
    return data;
  }

  async function videoTags(file) {
    if (!/\.(mp4|m4v|mov)$/i.test(file.name)) return '';
    try {
      return Module.mediaVideoTags(await movieBox(file,8*1024*1024));
    } catch {
      return ''; // Optional metadata never prevents playback.
    }
  }

  async function calibration(file) {
    const tail = await read(file,file.size-328,file.size);
    const view = new DataView(tail.buffer);
    const total = view.getUint32(288,true);
    check(new TextDecoder().decode(tail.subarray(296)) === '8db42d694ccc418790edff439fe026bf' &&
      view.getUint32(252,true)===250 && total>=328 && total<=file.size, 'Missing X4 recording directory.');
    function record(id) {
      const start = view.getUint32(id*10+6,true), size = view.getUint32(id*10+2,true);
      check(tail[id*10]===id && start+size<=total-328, 'Invalid X4 calibration record.');
      return read(file,file.size-total+start,file.size-total+start+size);
    }
    return Promise.all([record(1),record(3)]);
  }

  function packet(file,track,i) {
    return read(file,track.spans[2*i],track.spans[2*i+1]);
  }

  function upload(ids,frames) {
    const gl = GLctx;
    const binding = gl.getParameter(gl.TEXTURE_BINDING_2D);
    const flip = gl.getParameter(gl.UNPACK_FLIP_Y_WEBGL);
    try {
      gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL,false);
      for (let i=0; i<frames.length; ++i) {
        const texture = GL.textures[ids[i]];
        check(texture && !gl.isContextLost(), 'WebGL video texture unavailable.');
        gl.bindTexture(gl.TEXTURE_2D,texture);
        gl.texSubImage2D(gl.TEXTURE_2D,0,0,0,gl.RGBA,gl.UNSIGNED_BYTE,frames[i]);
      }
    } finally {
      gl.pixelStorei(gl.UNPACK_FLIP_Y_WEBGL,flip);
      gl.bindTexture(gl.TEXTURE_2D,binding);
    }
  }

  // Fetch paired YUV profiles and scene grids in one draw. Use Godot's
  // uploaded textures, restoring its bindings before the headset draw.
  class Overlap {
    init(cal,frames) {
      let preview = null;
      if (cal) {
        const ctx = new OffscreenCanvas(960,1920).getContext('2d',{willReadFrequently:true});
        for (let i=0; i<2; ++i) ctx.drawImage(frames[i],0,i*960,960,960);
        preview = ctx.getImageData(0,0,960,1920).data;
      }
      this.matcher = new Module.WebSeam();
      const map = this.matcher.configure(cal,preview);
      this.width = map.width;
      this.rows = map.rows;
      this.pixels = new Uint8Array(map.width*map.rows*4);
      const gl = GLctx;
      this.program = gl.createProgram();
      const attach = (type,source) => {
        const shader = gl.createShader(type);
        gl.shaderSource(shader,'#version 300 es\n'+source);
        gl.compileShader(shader);
        gl.attachShader(this.program,shader);
        gl.deleteShader(shader);
      };
      attach(gl.VERTEX_SHADER,`
        layout(location=0) in vec3 coords;
        out vec3 uv;
        void main() {
          vec2 pixel = vec2(gl_VertexID % ${map.width},gl_VertexID / ${map.width});
          gl_Position = vec4((pixel+0.5)*2.0/vec2(${map.width},${map.rows})-1.0,0,1);
          gl_PointSize = 1.0;
          uv = coords;
        }`);
      attach(gl.FRAGMENT_SHADER,`
        precision highp float;
        uniform highp sampler2D a, b;
        in vec3 uv;
        out vec4 color;
        void main() {
          vec3 rgb = uv.z < 0.5 ? textureLod(a,uv.xy,0.0).rgb : textureLod(b,uv.xy,0.0).rgb;
          float y = dot(rgb,vec3(0.2126,0.7152,0.0722));
          color = vec4(y,0.5+(rgb.b-y)/1.8556,0.5+(rgb.r-y)/1.5748,1.0);
        }`);
      gl.linkProgram(this.program);
      check(gl.getProgramParameter(this.program,gl.LINK_STATUS),gl.getProgramInfoLog(this.program));
      const vao = gl.getParameter(gl.VERTEX_ARRAY_BINDING);
      const buffer = gl.getParameter(gl.ARRAY_BUFFER_BINDING);
      const render = gl.getParameter(gl.RENDERBUFFER_BINDING);
      const draw = gl.getParameter(gl.DRAW_FRAMEBUFFER_BINDING);
      const program = gl.getParameter(gl.CURRENT_PROGRAM);
      try {
        gl.useProgram(this.program);
        gl.uniform1i(gl.getUniformLocation(this.program,'b'),1);
        this.vao = gl.createVertexArray();
        gl.bindVertexArray(this.vao);
        this.buffer = gl.createBuffer();
        gl.bindBuffer(gl.ARRAY_BUFFER,this.buffer);
        gl.bufferData(gl.ARRAY_BUFFER,map.uv,gl.STATIC_DRAW);
        gl.enableVertexAttribArray(0);
        gl.vertexAttribPointer(0,3,gl.FLOAT,false,0,0);
        this.target = gl.createRenderbuffer();
        gl.bindRenderbuffer(gl.RENDERBUFFER,this.target);
        gl.renderbufferStorage(gl.RENDERBUFFER,gl.RGBA8,map.width,map.rows);
        this.fbo = gl.createFramebuffer();
        gl.bindFramebuffer(gl.DRAW_FRAMEBUFFER,this.fbo);
        gl.framebufferRenderbuffer(gl.DRAW_FRAMEBUFFER,gl.COLOR_ATTACHMENT0,gl.RENDERBUFFER,this.target);
        check(gl.checkFramebufferStatus(gl.DRAW_FRAMEBUFFER)===gl.FRAMEBUFFER_COMPLETE,'Camera overlap unavailable.');
      } finally {
        gl.bindFramebuffer(gl.DRAW_FRAMEBUFFER,draw);
        gl.bindRenderbuffer(gl.RENDERBUFFER,render);
        gl.bindVertexArray(vao);
        gl.bindBuffer(gl.ARRAY_BUFFER,buffer);
        gl.useProgram(program);
      }
      return map;
    }

    sample(ids,reset) {
      const gl = GLctx;
      const program = gl.getParameter(gl.CURRENT_PROGRAM);
      const vao = gl.getParameter(gl.VERTEX_ARRAY_BINDING);
      const draw = gl.getParameter(gl.DRAW_FRAMEBUFFER_BINDING);
      const read = gl.getParameter(gl.READ_FRAMEBUFFER_BINDING);
      const viewport = gl.getParameter(gl.VIEWPORT);
      const mask = gl.getParameter(gl.COLOR_WRITEMASK);
      const unit = gl.getParameter(gl.ACTIVE_TEXTURE);
      const flags = [gl.SCISSOR_TEST,gl.BLEND,gl.DITHER].filter(f=>gl.isEnabled(f));
      const textures = [];
      try {
        for (let i=0; i<2; ++i) {
          gl.activeTexture(gl.TEXTURE0+i);
          textures.push(gl.getParameter(gl.TEXTURE_BINDING_2D));
          gl.bindTexture(gl.TEXTURE_2D,GL.textures[ids[i]]);
        }
        for (const f of flags) gl.disable(f);
        gl.useProgram(this.program);
        gl.bindVertexArray(this.vao);
        gl.bindFramebuffer(gl.FRAMEBUFFER,this.fbo);
        gl.colorMask(true,true,true,true);
        gl.viewport(0,0,this.width,this.rows);
        gl.drawArrays(gl.POINTS,0,this.width*this.rows);
        gl.readPixels(0,0,this.width,this.rows,gl.RGBA,gl.UNSIGNED_BYTE,this.pixels);
      } finally {
        gl.bindFramebuffer(gl.DRAW_FRAMEBUFFER,draw);
        gl.bindFramebuffer(gl.READ_FRAMEBUFFER,read);
        gl.viewport(...viewport);
        gl.colorMask(...mask);
        gl.bindVertexArray(vao);
        gl.useProgram(program);
        for (const f of flags) gl.enable(f);
        for (let i=0; i<textures.length; ++i) {
          gl.activeTexture(gl.TEXTURE0+i);
          gl.bindTexture(gl.TEXTURE_2D,textures[i]);
        }
        gl.activeTexture(unit);
      }
      return this.matcher.match(this.pixels,reset);
    }

    close() {
      this.matcher?.delete();
      const gl = GLctx;
      gl.deleteFramebuffer(this.fbo);
      gl.deleteRenderbuffer(this.target);
      gl.deleteVertexArray(this.vao);
      gl.deleteBuffer(this.buffer);
      gl.deleteProgram(this.program);
    }
  }

  class Camera {
    constructor(path) {
      this.file = files.get(path);
      this.max = /\.360$/i.test(path);
      this.error = '';
      this.running = false;
      this.closed = false;
      this.shown = 0;
      this.position = 0;
      this.ready = false;
      this.open().catch(e=>this.fail(e));
    }

    fail(error) {
      if (!this.closed && !this.error) {
        this.error = error.message || String(error);
        this.dispose();
      }
    }

    async open() {
      check(this.file, 'Choose the recording again in Files.');
      if (!window.VideoDecoder || !window.AudioDecoder || !window.AudioContext) {
        window.VRPanel.cameraHelp('WebCodecs or Web Audio is unavailable in this browser.');
        throw new Error('Camera playback needs WebCodecs and Web Audio. See Help for setup.');
      }
      this.data = await index(this.file,this.max);
      if (this.closed) return;
      const {front,rear,frames,audio} = this.data;
      this.duration = frames*frameTime;
      check(Math.abs(audio.spans.length/2*audioTime-this.duration)<0.2,'Unmatched camera audio.');
      this.videoConfigs = [front,rear].map(track=>({
        codec: 'hvc1.1.6.L'+track.description[12]+(this.max ? '' : '.80'),
        codedWidth: track.width, codedHeight: track.height,
        description: track.description, optimizeForLatency: true
      }));
      this.audioConfig = {codec:'mp4a.40.2', sampleRate:48000, numberOfChannels:2,
        description:new Uint8Array([0x11,0x90])};
      for (const config of this.videoConfigs) {
        if (!(await VideoDecoder.isConfigSupported(config)).supported) {
          if (this.closed) return;
          window.VRPanel.cameraHelp('This browser cannot decode HEVC at '+config.codedWidth+' × '+config.codedHeight+' per lens.');
          throw new Error('HEVC unavailable. Open Help for graphics settings or try the desktop player.');
        }
      }
      check((await AudioDecoder.isConfigSupported(this.audioConfig)).supported,
        'This browser cannot decode the camera’s AAC audio.');
      if (!this.max) {
        const [info,gyro] = await calibration(this.file);
        if (this.closed) return;
        this.cal = Module.cameraCalibration(info,gyro,frames);
        check(!this.cal.error,this.cal.error);
      }
      if (this.closed) return;
      this.context = new AudioContext({sampleRate:48000});
      this.gain = this.context.createGain();
      this.gain.connect(this.context.destination);
      this.seek(0);
    }

    dispose() {
      const q = this.queue;
      this.queue = null;
      if (!q) return;
      for (const d of q.decoders) if (d.state !== 'closed') d.close();
      for (const side of q.video) for (const frame of side.values()) frame.close();
      for (const node of q.sources) node.stop();
    }

    close() {
      if (this.closed) return;
      this.closed = true;
      this.dispose();
      this.overlap?.close();
      if (this.context) this.context.close();
    }

    play(run) {
      this.running = run;
      if (run) this.context.resume().catch(e=>this.fail(e));
      else this.context.suspend().catch(e=>this.fail(e));
    }

    seek(seconds) {
      if (this.closed || this.error) return;
      this.dispose();
      const {front,rear,frames} = this.data;
      const target = Math.max(0,Math.min(frames-1,Math.round(seconds/frameTime)));
      let key = target;
      while (key && (!front.key[key] || !rear.key[key])) --key;
      this.position = target*frameTime;
      const q = this.queue = {
        target, next:key, shown:target-1, video:[new Map(),new Map()], audio:[],
        nextAudio:Math.floor(this.position/audioTime), sources:new Set(),
        decoders:[], base:null, first:true, videoBusy:false, audioBusy:false,
        horizon:new Map(), progress:performance.now()
      };
      const error = e=>{ if (q===this.queue) this.fail(e); };
      try {
        for (let side=0; side<2; ++side) {
          const decoder = new VideoDecoder({error:e=>{
            if (q===this.queue) window.VRPanel.cameraHelp('The HEVC decoder stopped. This recording needs two simultaneous decoders.');
            error(e);
          },output:frame=>{
            const config = this.videoConfigs[side];
            if (frame.displayWidth!==config.codedWidth || frame.displayHeight!==config.codedHeight) {
              frame.close();
              error(new Error('Camera resolution changed.'));
              return;
            }
            const i = Math.round(frame.timestamp/(frameTime*1e6));
            if (q!==this.queue || i<=q.shown) frame.close();
            else q.video[side].set(i,frame);
          }});
          q.decoders.push(decoder);
          decoder.configure(this.videoConfigs[side]);
        }
        const sound = new AudioDecoder({error,output:data=>{
          try {
            if (q!==this.queue) return;
            const buffer = this.context.createBuffer(2,data.numberOfFrames,data.sampleRate);
            for (let i=0; i<2; ++i)
              data.copyTo(buffer.getChannelData(i),{planeIndex:i,format:'f32-planar'});
            q.audio.push({time:data.timestamp/1e6,buffer});
          } finally { data.close(); }
        }});
        q.decoders.push(sound);
        sound.configure(this.audioConfig);
        this.pump(q);
      } catch (e) { error(e); }
    }

    async video(q) {
      const {front,rear,frames,motion} = this.data;
      // Limit both queued decoder work and retained GPU surfaces, even
      // when a decoder stalls or the tab stops receiving animation frames.
      while (q===this.queue && q.next<frames && q.next<=q.shown+8 &&
             q.decoders[0].decodeQueueSize<6 && q.decoders[1].decodeQueueSize<6) {
        const group = Math.floor(q.next/30);
        if (motion && !q.horizon.has(group)) {
          const bytes = await packet(this.file,motion,group);
          if (q!==this.queue) return;
          const data = Module.cameraCalibration(null,bytes,0);
          check(!data.error,data.error);
          const required = Math.min(30,frames-group*30);
          check(data.horizon.length/9 >= required-Number((group+1)*30>=frames),
            'Incomplete GoPro motion data.');
          q.horizon.set(group,data.horizon);
          q.horizon.delete(group-2);
        }
        // A synchronous seam readback can span a packet interval. Keep
        // two pairs in flight, respecting both queues and motion groups.
        const count = Math.min(2,frames-q.next,q.shown+9-q.next,
          6-q.decoders[0].decodeQueueSize,6-q.decoders[1].decodeQueueSize,
          motion ? 30-q.next%30 : 2);
        const reads = [];
        for (let i=q.next; i<q.next+count; ++i)
          reads.push(packet(this.file,front,i),packet(this.file,rear,i));
        const packets = await Promise.all(reads);
        if (q!==this.queue) return;
        for (let n=0; n<count; ++n) {
          const i = q.next++;
          for (let side=0; side<2; ++side) {
            const track = side ? rear : front;
            q.decoders[side].decode(new EncodedVideoChunk({
              type:track.key[i] ? 'key' : 'delta',timestamp:Math.round(i*frameTime*1e6),data:packets[2*n+side]
            }));
          }
        }
        if (q.next===frames) await Promise.all([q.decoders[0].flush(),q.decoders[1].flush()]);
      }
    }

    async audio(q) {
      const track = this.data.audio;
      while (q===this.queue && q.nextAudio<track.spans.length/2 &&
             q.nextAudio*audioTime<this.position+0.5 && q.decoders[2].decodeQueueSize<16) {
        // Keep AAC ahead even when the render thread is busy uploading
        // two high-resolution surfaces. Submit in timestamp order after the read.
        const reads = [];
        const limit = Math.min(track.spans.length/2, q.nextAudio+4,
          q.nextAudio+16-q.decoders[2].decodeQueueSize);
        for (let i=q.nextAudio; i<limit && i*audioTime<this.position+0.5; ++i)
          reads.push(packet(this.file,track,i));
        const packets = await Promise.all(reads);
        if (q!==this.queue) return;
        for (const data of packets) {
          const i = q.nextAudio++;
          q.decoders[2].decode(new EncodedAudioChunk({
            type:'key',timestamp:Math.round(i*audioTime*1e6),data
          }));
        }
        if (q.nextAudio===track.spans.length/2) await q.decoders[2].flush();
      }
    }

    pump(q) {
      for (const type of ['video','audio']) {
        const busy = type+'Busy';
        if (q[busy]) continue;
        q[busy] = true;
        this[type](q).catch(e=>{ if (q===this.queue) this.fail(e); })
          .finally(()=>{ q[busy] = false; });
      }
    }

    tick(a,b,volume) {
      const q = this.queue;
      if (!q) return this.error ? -1 : 0;
      try {
        this.pump(q);
        const now = this.context.currentTime;
        this.gain.gain.value = volume;
        if (this.running && !q.first) {
          if (q.base===null) q.base = now+0.035-this.position;
          this.position = Math.min(this.duration,Math.max(this.position,now-q.base));
          while (q.audio.length) {
            const {time,buffer} = q.audio.shift();
            const when = q.base+time;
            const offset = Math.max(0,now-when,q.target*frameTime-time);
            if (offset>=buffer.duration) continue;
            const node = this.context.createBufferSource();
            node.buffer = buffer;
            node.connect(this.gain);
            q.sources.add(node);
            node.onended = ()=>q.sources.delete(node);
            node.start(when+offset,offset);
          }
          if (this.position>=this.duration) return 3;
          // A hidden tab may stop receiving frames while Web Audio runs.
          if (this.position-q.shown*frameTime>1.5 && !document.hidden) {
            this.seek(this.position);
            return 0;
          }
        }
        if (!this.running && !q.first) {
          q.progress = performance.now();
          return 2;
        }
        const due = Math.floor(this.position/frameTime+0.0001);
        let i = Math.min(due,q.next-1);
        while (i>q.shown && (!q.video[0].has(i) || !q.video[1].has(i))) --i;
        if (i<=q.shown) {
          check(performance.now()-q.progress<12000,'HEVC playback stalled. Try the desktop player.');
          return q.first ? 0 : 2;
        }
        const h = this.max ? q.horizon.get(Math.floor(i/30)) : this.cal.horizon;
        const start = Math.min(h.length-9,9*(this.max ? i%30 : i));
        this.orientation = h.subarray(start,start+9);
        const ids = [a,b], frames = [q.video[0].get(i),q.video[1].get(i)];
        if (!this.overlap) {
          this.overlap = new Overlap();
          this.lenses = this.overlap.init(this.cal || null,frames);
        }
        upload(ids,frames);
        this.seam = this.overlap.sample(ids,q.first);
        for (const map of q.video) for (const [index,frame] of map) {
          if (index<=i) { frame.close(); map.delete(index); }
        }
        q.progress = performance.now();
        q.shown = i;
        q.first = false;
        this.ready = true;
        ++this.shown;
        return 1;
      } catch (e) { this.fail(e); return -1; }
    }
  }

  return {
    retainFile(path,file) { files.set(path,file); },
    openVideo: path=>new window.LocalVideo(files.get(path),upload,videoTags),
    openCamera: path=>new Camera(path)
  };
};
