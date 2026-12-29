// Simulate the browser boundary. Exercise the exported engine, its WebXR
// interface, viewport, playback core and monitor controls without a headset.
const assert = require('node:assert/strict');

function installRuntime() {
  const xr = new EventTarget();
  Object.defineProperty(navigator,'xr',{value:xr});
  xr.available = true;
  xr.requests = 0;
  xr.isSessionSupported = async mode => mode==='immersive-vr' && xr.available;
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
      xr.space = name;
      return new EventTarget();
    };
    session.updateRenderState = state => { session.renderState = state; };
    const transform = x => ({matrix:new Float32Array([1,0,0,0,0,1,0,0,0,0,1,0,x,1.26,0,1])});
    const views = [-0.032,0.032].map(x => ({
      eye:x<0?'left':'right',transform:transform(x),
      projectionMatrix:new Float32Array([1,0,0,0,0,1,0,0,0,0,-1,-1,0,0,-0.1,0])
    }));
    session.requestAnimationFrame = cb => requestAnimationFrame(time=>{
      if (session.ended) return;
      cb(time,{getViewerPose:()=>({transform:transform(0),views})});
      if (xr.rightView && !xr.stereo) {
        const gl=document.getElementById('canvas').getContext('webgl2');
        const binding=gl.getParameter(gl.READ_FRAMEBUFFER_BINDING);
        gl.bindFramebuffer(gl.READ_FRAMEBUFFER,null);
        const left=new Uint8Array(4),right=new Uint8Array(4);
        gl.readPixels(160,160,1,1,gl.RGBA,gl.UNSIGNED_BYTE,left);
        gl.readPixels(480,160,1,1,gl.RGBA,gl.UNSIGNED_BYTE,right);
        gl.bindFramebuffer(gl.READ_FRAMEBUFFER,binding);
        xr.stereo=left[0]>240 && left[2]<15 && right[0]<15 && right[2]>240;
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
  await shot('monitor');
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
  console.log('WebXR detection, denial, simulated stereo session, presence and exits');
}
module.exports={installRuntime,checkPanel,checkXR};
