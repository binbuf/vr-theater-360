// Simulate the browser boundary. Exercise the exported engine, its WebXR
// interface, viewport, playback core and monitor controls without a headset.
const assert = require('node:assert/strict');

function installRuntime() {
  const xr = new EventTarget();
  Object.defineProperty(navigator,'xr',{value:xr});
  xr.available = true;
  xr.requests = 0;
  xr.checks = 0;
  xr.isSessionSupported = async mode => {
    xr.checks++;
    return mode==='immersive-vr' && xr.available;
  };
  xr.requestSession = async (mode,options) => {
    xr.requests++;
    if (!navigator.userActivation.isActive || mode!=='immersive-vr' ||
        !options.optionalFeatures.includes('local-floor')) throw Error('Invalid request');
    if (xr.deny) throw new DOMException('Test denial','NotAllowedError');
    const session = xr.current = new EventTarget();
    session.visibilityState = xr.requests===3 ? 'hidden' : 'visible';
    session.setVisibility = value => {
      session.visibilityState = value;
      session.dispatchEvent(new Event('visibilitychange'));
    };
    session.end = async () => {
      if (session.ended) return;
      session.ended = true;
      setTimeout(()=>session.dispatchEvent(new Event('end')),0);
    };
    session.requestReferenceSpace = async name => {
      if (xr.localOnly && name!=='local') throw new DOMException('No floor','NotSupportedError');
      xr.space = name;
      return new EventTarget();
    };
    session.updateRenderState = state => { session.renderState = state; };
    const transform = x => ({matrix:new Float32Array([1,0,0,0,0,1,0,0,0,0,1,0,x,xr.localOnly?0:1.65,0,1])});
    session.controller = (handedness,x) => ({
      handedness,targetRayMode:'tracked-pointer',targetRaySpace:{x,y:-0.07,z:-0.45},
      gamepad:{mapping:'xr-standard',buttons:Array.from({length:6},()=>({value:0})),axes:[0,0,0,0]}
    });
    // Already present at requestSession resolution. No initial change event.
    session.inputSources = [session.controller('left',-0.18),session.controller('right',0.18)];
    session.change = (added,removed) => {
      session.inputSources = session.inputSources.filter(s=>!removed.includes(s)).concat(added);
      session.dispatchEvent(Object.assign(new Event('inputsourceschange'),{added,removed}));
    };
    const frame = {
      getViewerPose:()=>({transform:transform(0),views}),
      getPose:space=>{
        if(space.lost) return null;
        const pose=transform(space.x);
        pose.matrix[13]+=space.y;
        pose.matrix[14]=space.z;
        return {transform:pose};
      }
    };
    session.input = (type,inputSource) => session.dispatchEvent(Object.assign(new Event(type),{frame,inputSource}));
    const views = [-0.032,0.032].map(x => ({
      eye:x<0?'left':'right',transform:transform(x),
      projectionMatrix:new Float32Array([1,0,0,0,0,1,0,0,0,0,-1,-1,0,0,-0.1,0])
    }));
    session.requestAnimationFrame = cb => requestAnimationFrame(time=>{
      if (session.ended) return;
      cb(time,frame);
      if (xr.rightView && (!xr.stereo || session.sample || session.inspectMenu)) {
        const gl=document.getElementById('canvas').getContext('webgl2');
        const binding=gl.getParameter(gl.READ_FRAMEBUFFER_BINDING);
        gl.bindFramebuffer(gl.READ_FRAMEBUFFER,null);
        const left=new Uint8Array(4),right=new Uint8Array(4);
        gl.readPixels(160,160,1,1,gl.RGBA,gl.UNSIGNED_BYTE,left);
        gl.readPixels(480,160,1,1,gl.RGBA,gl.UNSIGNED_BYTE,right);
        xr.stereo ||= left[0]>240 && left[2]<15 && right[0]<15 && right[2]>240;
        if (session.inspectMenu) {
          // The gold title sits below the tab row and spans both eyes.
          session.title = [160,480].map(x=>{
            const pixels = new Uint8Array(110*14*4);
            gl.readPixels(x-55,148,110,14,gl.RGBA,gl.UNSIGNED_BYTE,pixels);
            let gold = 0;
            for (let i=0; i<pixels.length; i+=4)
              if (pixels[i]>100 && pixels[i+1]>80 && pixels[i]-pixels[i+2]>35) ++gold;
            return gold;
          });
          session.inspectMenu = false;
        }
        if (session.sample) {
          const pixel = new Uint8Array(4);
          gl.readPixels(...session.sample,1,1,gl.RGBA,gl.UNSIGNED_BYTE,pixel);
          session.pixel=Array.from(pixel);
          session.sample=null;
        }
        gl.bindFramebuffer(gl.READ_FRAMEBUFFER,binding);
      }
    });
    return session;
  };
  WebGL2RenderingContext.prototype.makeXRCompatible = async () => {};
  window.XRWebGLBinding = undefined;
  window.XRWebGLLayer = class {
    constructor() { this.framebuffer=null; this.framebufferWidth=640; this.framebufferHeight=320; }
    getViewport(view) {
      if (view.eye==='right') xr.rightView = true;
      return {x:view.eye==='left'?0:320,y:0,width:320,height:320};
    }
  };
}

async function checkPanel(page,shot) {
  if (await page.locator('#start[open]').count()) await page.locator('#flat').click();
  await page.locator('#help').click({timeout:6000});
  await page.locator('dialog[open]').waitFor();
  assert.match(await page.locator('#angle').textContent(),/chrome:\/\/flags\/#use-angle/);
  await page.locator('#dismiss').click();
  // Isolate HEVC rejection from actual hardware availability on CI.
  await page.evaluate(async () => {
    const saved=VideoDecoder.isConfigSupported;
    VideoDecoder.isConfigSupported=async()=>({supported:false});
    try {
      const track={width:3840,height:3840,description:new Uint8Array(13)};
      const adapter=window.createCameraAdapter({cameraIndex:()=>({
        front:track,rear:track,frames:1,audio:{spans:[0,1]}
      })});
      adapter.retainCamera('test.insv',new File([Uint8Array.of(0,0,0,16,109,111,111,118,0,0,0,0,0,0,0,0)],'test.insv'));
      const movie=adapter.openCamera('test.insv');
      await new Promise(resolve=>{
        const deadline=performance.now()+2500;
        const check=()=>movie.error || performance.now()>deadline ? resolve() : setTimeout(check,15);
        check();
      });
      movie.close();
    } finally { VideoDecoder.isConfigSupported=saved; }
  });
  await page.locator('dialog[open]').waitFor({timeout:3000});
  assert.match(await page.locator('#problem').textContent(),/HEVC/);
  await shot('camera-help');
  await page.keyboard.press('Escape');
  await page.locator('dialog[open]').waitFor({state:'hidden',timeout:3000});
}

async function checkXR(page,shot) {
  const xr = page.locator('#xr');
  await xr.waitFor({timeout:5000});
  assert.equal(await page.evaluate(()=>navigator.xr.requests),0);
  await page.evaluate(()=>navigator.xr.available=false);
  await xr.click();
  await page.locator('#player-help[open]').waitFor({timeout:3000});
  assert.equal(await page.evaluate(()=>navigator.xr.requests),0);
  await page.locator('#dismiss').click();
  await page.evaluate(()=>{
    navigator.xr.available=false;
    navigator.xr.dispatchEvent(new Event('devicechange'));
  });
  await xr.waitFor({state:'hidden',timeout:3000});
  await page.evaluate(()=>{
    navigator.xr.available=true;
    navigator.xr.deny=true;
    navigator.xr.dispatchEvent(new Event('devicechange'));
  });
  await xr.click({timeout:4000});
  await page.locator('dialog[open]').waitFor({timeout:4000});
  assert.match(await page.locator('#problem').textContent(),/NotAllowedError/);
  await page.locator('#dismiss').click();
  await page.evaluate(()=>{
    navigator.xr.deny=false;
    const api=window.VRPlayerBridge,call=api.coreCall;
    window.presence=[];
    api.coreCall=(id,name,args)=>{
      const result=call(id,name,args);
      if(name==='set_presence') window.presence.push(JSON.parse(api.coreSnapshot(id)).present);
      return result;
    };
  });
  await xr.click();
  await page.waitForFunction(()=>navigator.xr.stereo,null,{timeout:8000});
  assert.equal(await page.evaluate(()=>navigator.xr.space),'local-floor');
  const tracked = text=>page.waitForFunction(t=>document.querySelector('#controllers').textContent.startsWith(t),text,{timeout:5000});
  await tracked('Both');
  await shot('monitor');
  const sample = async (x,y) => {
    await page.evaluate(p=>navigator.xr.current.sample=p,[x,y]);
    await page.waitForFunction(()=>!navigator.xr.current.sample,null,{timeout:4000});
    return page.evaluate(()=>navigator.xr.current.pixel);
  };
  // The right remote must actually occlude the red panorama in the left eye.
  assert.ok((await sample(235,135))[1]>20,'Right remote missing from headset view');
  await page.evaluate(()=>navigator.xr.current.inputSources[1].targetRaySpace.lost=true);
  await tracked('Left');
  assert.ok((await sample(235,135))[1]<15,'Remote remains after losing tracking');
  await page.evaluate(()=>{
    const s=navigator.xr.current;
    s.change([s.controller('right',0.18)],[s.inputSources[1]]);
  });
  await tracked('Both');
  await page.evaluate(()=>navigator.xr.current.inputSources[1].gamepad.buttons[3].value=1);
  await page.waitForTimeout(500);
  assert.ok((await sample(160,160))[0]<230,'Controller did not open menu');
  await page.evaluate(()=>{
    const s=navigator.xr.current;
    const hand=s.controller('none',0.69);
    hand.gamepad=null;
    Object.assign(hand.targetRaySpace,{y:0.26,z:-1.0});
    s.change([hand],s.inputSources);
  });
  await tracked('Right');
  // Simulate a browser that does not grant activation to a tracked pointer.
  await page.evaluate(()=>{
    const s=navigator.xr.current;
    Object.assign(s.inputSources[0].targetRaySpace,{x:-0.52,y:0.035});
    const original=HTMLInputElement.prototype.showPicker;
    HTMLInputElement.prototype.showPicker=function() {
      HTMLInputElement.prototype.showPicker=original;
      throw new DOMException('Desktop click required','NotAllowedError');
    };
    s.input('selectstart',s.inputSources[0]);
    s.input('selectend',s.inputSources[0]);
  });
  await page.locator('#choose').waitFor({timeout:5000});
  const chooser = page.waitForEvent('filechooser',{timeout:5000});
  await page.locator('#choose').click();
  const dialog = await chooser;
  const title = async () => {
    await page.evaluate(()=>navigator.xr.current.inspectMenu=true);
    await page.waitForFunction(()=>!navigator.xr.current.inspectMenu,null,{timeout:4000});
    return page.evaluate(()=>navigator.xr.current.title);
  };
  assert.ok((await title()).every(n=>n>20),'Missing file picker notice in VR');
  await dialog.element().evaluate(input=>input.dispatchEvent(new Event('cancel')));
  await page.waitForTimeout(450);
  assert.ok((await title()).every(n=>n<20),'File picker notice remained after cancel');
  console.log('Desktop activation fallback, stereo file chooser notice and cancellation');
  await page.evaluate(()=>{
    const s=navigator.xr.current;
    Object.assign(s.inputSources[0].targetRaySpace,{x:0.69,y:0.26});
    s.input('selectstart',s.inputSources[0]);
    s.input('selectend',s.inputSources[0]);
  });
  await page.waitForTimeout(600);
  assert.ok((await sample(160,160))[0]>240,'Select did not close menu');
  await page.evaluate(()=>{
    const session=navigator.xr.current;
    for (const v of ['visible-blurred','hidden','visible']) session.setVisibility(v);
  });
  assert.deepEqual(await page.evaluate(()=>window.presence),[true,true,false,true]);
  await xr.click();
  await page.locator('#help').waitFor({timeout:4000});
  await page.waitForFunction(()=>navigator.xr.current.ended);
  await page.waitForTimeout(350);
  await xr.click();
  await page.waitForFunction(()=>navigator.xr.requests===3 && !navigator.xr.current.ended);
  await page.locator('#player-tools.active').waitFor({timeout:5000});
  assert.equal(await page.evaluate(()=>window.presence.at(-1)),false);
  assert.equal(await page.locator('#player-tools strong').textContent(),'Headset view hidden');
  await page.evaluate(()=>navigator.xr.current.end());
  await page.locator('#help').waitFor({timeout:4000});
  assert.equal(await page.evaluate(()=>window.presence.at(-1)),true);
  console.log('WebXR entry checks, denial, stereo, controller poses, replacement, menu, select, presence and exits');
}
async function checkStartup(page) {
  await page.reload();
  await page.locator('#start[open]').waitFor({timeout:12000});
  const checks = await page.evaluate(()=>{
    navigator.xr.localOnly=true;
    return navigator.xr.checks;
  });
  await page.locator('#start-vr').click();
  const tracked = text=>page.waitForFunction(t=>document.querySelector('#controllers').textContent.startsWith(t),text,{timeout:7000});
  await tracked('Both');
  assert.ok(await page.evaluate(()=>navigator.xr.checks)>checks);
  assert.equal(await page.evaluate(()=>navigator.xr.space),'local');
  await page.evaluate(()=>{
    const s=navigator.xr.current;
    s.change([],s.inputSources);
  });
  await tracked('Waiting');
  await page.evaluate(()=>{
    const s=navigator.xr.current;
    s.setVisibility('visible-blurred');
    // Controller already present when the system overlay returns focus.
    const left=s.controller('left',0.55);
    Object.assign(left.targetRaySpace,{y:0.26,z:-1.0});
    s.inputSources=[left];
    s.setVisibility('visible');
  });
  await tracked('Left');
  // Aim the remaining controller at Exit VR. Verify normal analog input
  // works alongside the select-only path exercised in checkXR.
  await page.evaluate(()=>navigator.xr.current.inputSources[0].gamepad.buttons[0].value=1);
  await page.waitForTimeout(400);
  await page.evaluate(()=>navigator.xr.current.inputSources[0].gamepad.buttons[0].value=0);
  await page.locator('#help').waitFor({timeout:5000});
  assert.equal(await page.evaluate(()=>navigator.xr.current.ended),true);
  console.log('Startup VR, local fallback, overlay recovery and left trigger exit');
}
module.exports={installRuntime,checkPanel,checkXR,checkStartup};
