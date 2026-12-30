// Test the exported Godot site over HTTP, including its actual canvas hit targets.
const {chromium} = require('playwright-core');
const fs = require('node:fs');
const {PNG} = require('pngjs');
const path = require('node:path');
const http = require('node:http');
const {execFileSync} = require('node:child_process');

// Synthetic local clips exercise real browser decoders without shipping media.
function videoFixture(dir, webm) {
  const output = path.join(dir, webm ? 'test.webm' : 'test_VR180_SBS.mp4');
  const source = webm ? 'testsrc2=s=320x180:r=12' :
    "color=red:s=384x192:r=12,drawbox=x=192:w=192:h=192:c=blue:t=fill,drawbox=w=192:h=192:c=lime:t=fill:enable='gte(t,5)'";
  execFileSync('ffmpeg',['-v','error','-y','-f','lavfi','-i',source,
    '-f','lavfi','-i','anullsrc=r=48000:cl=stereo','-t','12','-g','12',
    '-c:v',webm?'libvpx-vp9':'libx264','-c:a',webm?'libopus':'aac',output]);
  return path.resolve(output);
}
const {installRuntime,checkPanel,checkXR,checkStartup} = require('./web_xr.js');
const dir = path.resolve(process.argv[2] || 'build/web/release');
const server = http.createServer((req,res) => {
  const file = path.basename(new URL(req.url, 'http://localhost').pathname);
  if (!fs.existsSync(path.join(dir,file)) || !file) return res.writeHead(404).end();
  const mime = {'.html':'text/html','.js':'text/javascript','.wasm':'application/wasm','.png':'image/png'};
  res.setHeader('Content-Type',mime[path.extname(file)] || 'application/octet-stream');
  fs.createReadStream(path.join(dir,file)).pipe(res);
});
(async () => {
  await new Promise(resolve => server.listen(0, '127.0.0.1', resolve));
  const browser = await chromium.launch({channel:'chrome',headless:true,args:['--enable-unsafe-swiftshader']});
  const page = await browser.newPage({viewport:{width:1280,height:720}});
  const errors = [];
  const screenshots = 'build/browser-tests';
  fs.mkdirSync(screenshots,{recursive:true});
  page.on('console', msg => {
    if (msg.type()==='error' || /SCRIPT ERROR|WARNING:|ERROR:|GL_INVALID|GL_OUT_OF_MEMORY/.test(msg.text())) errors.push(msg.text());
  });
  page.on('pageerror',e=>errors.push(e.message));
  page.on('request',request=>{
    if (/^https?:/.test(request.url()) && (new URL(request.url()).hostname!=='127.0.0.1' || request.method()!=='GET'))
      errors.push('Unexpected network request: '+request.url());
  });
  const shot = name => page.screenshot({path:path.join(screenshots,name+'.png')});
  const wait = ms => page.waitForTimeout(ms);
  const click = async(x,y)=>{await page.mouse.move(x,y);await wait(280);await page.mouse.down();await wait(320);await page.mouse.up();await wait(550)};
  try {
    const launch = await page.goto('http://127.0.0.1:'+server.address().port+'/player/index.html');
    if (!(await launch.text()).includes('class="show-image--false')) throw Error('Launch image enabled');
    await page.waitForFunction(()=>window.VRPlayerBridge?.ready,null,{timeout:18000});
    await wait(2200);
    await shot("landing");
    await checkPanel(page,shot);
    await click(780,665); // Open media
    await shot("menu");
    // Observe real Godot backend feedback without substituting a decoder.
    await page.evaluate(() => {
      const api = window.VRPlayerBridge;
      const call = api.coreCall;
      api.coreCall = (id, name, args) => {
        const result = call(id,name,args);
        if (['observe_load_completed','observe_play_confirmed','observe_position'].includes(name)) {
          window.playbackId = id;
          window.observed = JSON.parse(api.coreSnapshot(id));
        }
        return result;
      };
    });
    // Exercise the picker even on CI hosts without a hardware HEVC decoder.
    await page.evaluate(()=>{
      const bridge=window.VRPlayerBridge;
      const open=bridge.openCamera;
      bridge.openCamera=path=>window.movie=open(path);
      const video=bridge.openVideo;
      bridge.openVideo=path=>window.localMovie=video(path);
    });
    const badPicker=page.waitForEvent('filechooser',{timeout:6000});
    await click(445,348);
    const invalid=await badPicker;
    const accept=await invalid.element().getAttribute('accept');
    if (!accept.includes('.insv') || !accept.includes('.360')) throw Error('Missing camera picker');
    await invalid.setFiles({name:'invalid.360', mimeType:'application/octet-stream',buffer:Buffer.alloc(32)});
    await page.waitForFunction(()=>window.movie?.error && window.movie.closed,null,{timeout:8000});
    console.log('Invalid camera rejected, picker remains usable');
    await page.evaluate(()=>window.movie=null);

    for (const ext of ['.mp4','.webm','.mov','.m4v','.mkv'])
      if (!accept.split(',').includes(ext)) throw Error('Missing '+ext+' picker');
    const pickVideo = async file=>{
      const picker=page.waitForEvent('filechooser',{timeout:6000});
      await click(445,348);
      await (await picker).setFiles(file);
    };
    await pickVideo({name:'broken.mp4',mimeType:'video/mp4',buffer:Buffer.alloc(32)});
    await page.waitForFunction(()=>window.localMovie?.error && localMovie.closed,null,{timeout:8000});
    for (const webm of [false,true]) {
      await page.evaluate(()=>{window.previous=window.localMovie;window.localMovie=null;});
      if (!webm) await page.evaluate(()=>{
        const play=HTMLMediaElement.prototype.play;
        HTMLMediaElement.prototype.play=function(){
          HTMLMediaElement.prototype.play=play;
          return Promise.reject(new DOMException('Tap required','NotAllowedError'));
        };
      });
      await pickVideo(videoFixture(screenshots,webm));
      if (!webm) {
        await page.locator('#play-video').click({timeout:8000});
        await page.locator('#play-video').waitFor({state:'hidden',timeout:5000});
      }
      await page.waitForFunction(()=>window.localMovie && (localMovie.error ||
        localMovie.shown>3 && localMovie.position>0.4 && window.observed?.transport_playing),null,{timeout:12000});
      const error=await page.evaluate(()=>localMovie.error);
      if (error) throw Error(error);
      if (!await page.evaluate(()=>previous.closed && localMovie.video.src.startsWith('blob:')))
        throw Error('Browser video was not replaced cleanly');
      await page.keyboard.press('Space');
      await page.waitForFunction(()=>localMovie.video.paused);
      const center = async tag=>{
        const image=PNG.sync.read(await shot(tag));
        const offset=(360*image.width+640)*4;
        return image.data.subarray(offset,offset+3);
      };
      if (!webm && (await center('mp4-start'))[0]<220) throw Error('Expected red left-eye video');
      await page.evaluate(()=>VRPlayerBridge.coreCall(playbackId,'seek_to','[7]'));
      await page.waitForFunction(()=>Math.abs(localMovie.position-7)<0.1 && !localMovie.video.seeking &&
        !JSON.parse(VRPlayerBridge.coreSnapshot(playbackId)).seeking,null,{timeout:6000});
      await wait(250);
      if (!webm && (await center('mp4-seek'))[1]<220) throw Error('Paused seek did not update the video');
      await page.keyboard.press('Space');
      await page.waitForFunction(()=>localMovie.position>7.25 && !localMovie.video.paused);
      console.log(webm?'VP9 WebM':'H.264 MP4','play, pause, seek and resume');
      await page.keyboard.press('Escape');
      await wait(900);
    }

    // Optional local originals exercise WebCodecs, zero-copy file access,
    // paired presentation, paused seek, resumption and a 64-bit file offset.
    if (process.argv.length>3) {
      for (const file of process.argv.slice(3)) {
        const picker=page.waitForEvent('filechooser',{timeout:6000});
        await click(445,348);
        const input=await picker;
        await input.setFiles(path.resolve(file));
        await page.waitForFunction(()=>window.movie && (window.movie.error || window.movie.shown>5 && window.movie.position>1),null,{timeout:30000});
        const stats=()=>page.evaluate(()=>{
          const m=window.movie,q=m?.queue;
          return {error:m?.error,shown:m?.shown,position:m?.position,clock:m?.context?.state,audio:q?.sources.size,
             decoder:q?.decoders[0]?.state,queued:q?.next,left:q?.video[0].size,right:q?.video[1].size};
        });
        const ext=path.extname(file);
        const state=await stats();
        console.log(ext,state);
        if(state.error || !state.audio) throw Error(state.error || 'Silent recording');
        const corrected = await page.evaluate(()=>{
          const {seam,overlap} = window.movie;
          if (seam?.byteLength!==2*384*16) return false;
          const values = new Float32Array(seam.buffer,seam.byteOffset,384*8);
          const field = values.subarray(0,384*4), color = values.subarray(384*4);
          return field.every(Number.isFinite) && field.some((x,i)=>i%4===0 && Math.abs(x)>0.0001) &&
            field.some((x,i)=>i%4===1 && Math.abs(x)>0.00001) &&
            color.every((x,i)=>Number.isFinite(x) && (i%4===2 ? x>=0 && x<=18 : Math.abs(x)<=12.001)) &&
            color.some((x,i)=>i%4<2 && Math.abs(x)>0.01) &&
            overlap.rows===3*384+8 && overlap.width===66 &&
            overlap.pixels.some((x,i)=>i%8===0 && x>0) && overlap.pixels.some((x,i)=>i%8===4 && x>0);
        });
        if (!corrected) throw Error('Missing overlap samples or alignment field');
        const image=PNG.sync.read(await shot('camera'+ext+'.playing'));
        const shades=new Set();
        for(let y=0;y<image.height;y+=17) for(let x=0;x<image.width;x+=17)
          shades.add(image.data.readUInt32BE(4*(y*image.width+x)));
        if(shades.size<32) throw Error('Blank camera frame');
        await page.keyboard.press('Space');
        await wait(600);
        const paused=await stats();
        await page.keyboard.press('ArrowRight',{delay:160});
        await page.waitForFunction(t=>window.movie.position>t+28 && window.movie.queue?.first===false,paused.position,{timeout:16000});
        console.log('Paused seek',await stats());
        await shot('camera'+ext+'.seek');
        if(ext.toLowerCase()==='.insv' && fs.statSync(file).size>9e9) {
          await page.evaluate(()=>window.VRPlayerBridge.coreCall(window.playbackId,'seek_to','[360]'));
          await page.waitForFunction(()=>window.movie.position>359 && window.movie.queue?.first===false,null,{timeout:15000});
          console.log('Seek past 4 GiB',await stats());
          await shot('camera'+ext+'.late');
        }
        const restart=await stats();
        await page.keyboard.press('Space');
        await page.waitForFunction(t=>window.movie.position>t+0.5,restart.position,{timeout:6000});
        await page.keyboard.press('Escape');
        await wait(1000);
        await page.evaluate(()=>window.movie=null);
      }
    }
    for(const kind of [2,1]) {
      const picker = page.waitForEvent('filechooser',{timeout:5000});
      await click(445,348); // Add file in the Files tab
      const input=await picker;

      await input.setFiles(kind===2 ? path.resolve('icon.png') : {name:'test.ogv',mimeType:'video/ogg',buffer:Buffer.from(fs.readFileSync('tests/fixtures/test_clip.ogv.b64','ascii'),'base64')});
      await wait(1400);
      await shot("opened"+kind);

      await page.waitForFunction(k=>window.observed?.kind===k && window.observed.loaded && (k===2 || (window.observed.transport_playing && window.observed.position>0)),kind,{timeout:5500});
      console.log(kind===2 ? "Local image opened" : "Local Theora video playing");
      await page.keyboard.press('Escape');
      await wait(900);
      await shot("after"+kind);
    }
    await page.addInitScript(installRuntime);
    await page.reload();
    await page.waitForFunction(()=>window.VRPlayerBridge?.ready);
    await page.locator('#start[open]').waitFor({timeout:6000});
    await shot('start-vr');
    await page.locator('#flat').click();
    await wait(1600);
    await click(780,665);
    await shot('reloaded');
    const pattern = new PNG({width:384, height:192});
    for (let y=0; y<pattern.height; ++y) {
      for (let x=0; x<pattern.width; ++x) {
        pattern.data.writeUInt32BE(x < 192 ? 0xff0000ff : 0x0000ffff, (y*384+x)*4);
      }
    }
    const picker = page.waitForEvent('filechooser', {timeout:5000});
    await click(445,348);
    await (await picker).setFiles({name:'sample_VR180_SBS.png',mimeType:'image/png',buffer:PNG.sync.write(pattern)});
    await wait(1500);
    const preview = PNG.sync.read(await shot('vr180'));
    for (const x of [90,640,1180]) {
      const p = (360*preview.width+x)*4;
      if (preview.data[p]<240 || preview.data[p+2]>15) throw Error('Wrong VR180 eye or projection at x='+x);
    }
    console.log('VR180 SBS left eye fills the view');
    // Exercise stereo through a real video texture, with a known pair
    // of eye colours, throughout the simulated session and exit.
    await page.keyboard.press('Escape');
    await wait(900);
    await page.evaluate(()=>{
      const bridge=window.VRPlayerBridge, open=bridge.openVideo;
      bridge.openVideo=path=>window.localMovie=open(path);
    });
    await pickVideo(path.resolve(screenshots,'test_VR180_SBS.mp4'));
    await page.waitForFunction(()=>window.localMovie?.shown>2 && !localMovie.video.paused,null,{timeout:8000});
    await page.keyboard.press('Space');
    await page.waitForFunction(()=>localMovie.video.paused);
    await checkXR(page,shot);
    await wait(700);
    const flat = PNG.sync.read(await shot('after-xr'));
    if (flat.data[(360*flat.width+640)*4]<240) throw Error('Flat camera not restored');
    await checkStartup(page);
  } finally { await browser.close();server.close(); }
  if(errors.length)throw Error(errors[0]);
})().catch(e=>{console.error(e);process.exit(1);});
