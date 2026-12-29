// Browser controls stay on the monitor while Godot renders to the headset.
window.VRPanel = (() => {
  const root = document.createElement('div');
  root.id = 'player-tools';
  root.innerHTML = `
    <style>
      #player-tools, #player-tools dialog {color:#f6f6f7;font:16px/1.5 system-ui,sans-serif}
      #player-tools {position:fixed;top:14px;right:14px;display:flex;gap:8px;align-items:center}
      #player-tools [hidden] {display:none}
      #player-tools button {cursor:pointer;background:#17191eee;color:inherit;border:1px solid #ffffff38;
        border-radius:14px;min-height:44px;padding:8px 16px;font:600 15px system-ui}
      #player-tools button:hover {background:#363940}
      #player-tools button:focus-visible {outline:3px solid white;outline-offset:2px}
      #player-tools button.primary {background:#f2c990;color:#201c1a}
      #player-tools button.primary:hover {background:#ffdeae}
      #player-tools button:disabled {cursor:wait;opacity:.75}
      #player-tools.active {inset:0;justify-content:center;flex-direction:column;gap:20px;
        background:#0f1115;text-align:center;padding:20px}
      #player-tools dialog {box-sizing:border-box;width:min(520px,94vw);padding:24px;
        background:#191c22;border:1px solid #ffffff30;border-radius:20px;touch-action:pan-y;
        box-shadow:0 16px 70px #0009;overscroll-behavior:contain}
      #player-tools dialog::backdrop {background:#070a0ed9}
      #player-tools header {display:flex;align-items:center;justify-content:space-between;gap:12px}
      #player-tools h2 {font-size:22px;margin:0}
      #player-tools h3 {font-size:17px;color:#f2c990;margin:20px 0 4px}
      #player-tools ol {padding-left:22px;margin:6px 0}
      #player-tools p,#player-tools li {margin:6px 0;color:#dadce2}
      #player-tools code {user-select:all;color:#fff;background:#101216;padding:2px 4px;overflow-wrap:anywhere}
      #player-tools #problem {color:#ffcfab}
      #player-tools #start div {display:flex;gap:10px;flex-wrap:wrap;margin-top:20px}
      #player-tools #start p {margin-top:12px}
      #player-tools #controllers {color:#dadce2;max-width:32em}
    </style>
    <strong role="status" hidden></strong>
    <span id="controllers" role="status" hidden></span>
    <div id="desktop-picker" hidden>
      <p>Choose a local file to open in your headset.</p>
      <button id="choose" class="primary">Choose file</button>
      <button id="cancel-picker">Cancel</button>
    </div>
    <button id="play-video" class="primary" hidden>Tap to play</button>
    <button id="xr" class="primary" hidden>Enter VR</button>
    <button id="help" aria-haspopup="dialog">Help</button>
    <dialog id="start" aria-labelledby="start-title">
      <h2 id="start-title">Start in VR?</h2>
      <p>Wake your controllers, then choose <b>Enter VR</b> and allow headset access.</p>
      <p>To pick a local file first, stay on screen. You can enter VR at any time.</p>
      <div><button id="start-vr" class="primary">Enter VR</button><button id="flat">Stay on screen</button></div>
    </dialog>
    <dialog id="player-help" aria-labelledby="help-title">
      <header><h2 id="help-title">Player help</h2><button id="dismiss">Close</button></header>
      <p id="problem" role="alert" hidden></p>
      <section id="headset">
        <h3>VR headset</h3>
        <p id="availability" role="status"></p>
        <p>Choose <b>Enter VR</b> and allow headset access. Squeeze the grip or click a thumbstick to show controls, point and pull the trigger to select, or squeeze the grip to switch hands.</p>
        <p>If the controllers disappear, close the system overlay and wake them. Check tracking on the monitor. If needed, choose <b>Exit VR</b>, connect the controllers in your XR runtime and enter again.</p>
        <button id="retry">Check again</button>
      </section>
      <section id="video-help">
        <h3>Local video</h3>
        <p>Choose <b>Files → Add file</b> for MP4, WebM, MOV, M4V, MKV or OGV. For best compatibility use H.264 with AAC in MP4 or VP9 with Opus in WebM. Other codecs depend on the browser and device.</p>
        <p>If playback is blocked, press <b>Play</b> or Space. Use <b>Display</b> to select 180°, 360° or stereo if auto-detection misses the layout.</p>
      </section>
      <section id="camera-help">
        <h3>Camera playback · INSV and .360</h3>
        <p>Insta360 X4 8K30 and GoPro MAX 5.6K30 recordings need two HEVC decoders and AAC audio.</p>
        <ol>
          <li>In Chrome or Edge, open <b>Settings → System</b> and enable graphics acceleration.</li>
          <li>On Windows, paste <code id="angle"></code> into the address bar. Set <b>Choose ANGLE graphics backend</b> to <b>Default</b>. D3D11 WARP uses software rendering and can block HEVC.</li>
          <li>Relaunch the browser, reopen the player and select the original file again.</li>
        </ol>
        <p>If your GPU or browser still can’t decode both tracks, use the desktop player.</p>
      </section>
    </dialog>`;
  document.body.append(root);
  const get = selector => root.querySelector(selector);
  const xr = get('#xr'), help = get('#help'), dialog = get('#player-help');
  const start = get('#start'), controllers = get('#controllers');
  const picker = get('#desktop-picker');
  const status = get('strong'), availability = get('#availability');
  const canvas = document.getElementById('canvas');
  const edge = /Edg\//.test(navigator.userAgent);
  get('#angle').textContent = (edge ? 'edge' : 'chrome')+'://flags/#use-angle';

  let available = false, active = false, pending = false, serial = 0;
  let enabled = false, action, deferredHelp = '', startup = true;
  let session = null;
  function show(message='', camera=false) {
    if (active || pending) {
      deferredHelp = message;
      return;
    }
    get('#problem').textContent = message;
    get('#problem').hidden = !message;
    get('#help-title').textContent = camera ? 'Camera playback help' : 'Player help';
    get('#headset').hidden = camera;
    get('#video-help').hidden = camera || !!message;
    get('#camera-help').hidden = !camera && !!message;
    if (document.pointerLockElement) document.exitPointerLock();
    if (start.open) start.close();
    if (!dialog.open) dialog.showModal();
    dialog.scrollTop = 0;
  }
  get('#dismiss').onclick = () => dialog.close();
  dialog.onclose = () => canvas.focus();
  dialog.onkeydown = event => event.stopPropagation();
  start.onkeydown = event => event.stopPropagation();
  start.onclose = () => canvas.focus();
  get('#play-video').onclick = () => {
    action('play');
    canvas.focus();
  };
  get('#flat').onclick = () => start.close();
  help.onclick = () => show();

  function render() {
    root.classList.toggle('active',active);
    help.hidden = active || pending;
    status.hidden = !active;
    controllers.hidden = !active;
    xr.hidden = !available && !active && !pending;
    xr.disabled = pending;
    xr.textContent = active ? 'Exit VR' : pending ? 'Starting VR…' : 'Enter VR';
  }
  async function checkSupport() {
    let supported = false;
    let info;
    if (!isSecureContext) info = 'Open this player over HTTPS or localhost to use VR.';
    else if (!enabled || !navigator.xr?.isSessionSupported) info = 'WebXR is unavailable in this browser.';
    else {
      try {
        supported = await navigator.xr.isSessionSupported('immersive-vr');
        info = supported ? 'Immersive VR is available.' : 'No VR session available. Connect a headset and start its XR runtime, then check again.';
      } catch {
        info = 'Could not check WebXR. Check this site’s VR permissions and try again.';
      }
    }
    return {supported,info};
  }
  async function probe() {
    if (pending || active) return;
    const id = ++serial;
    const {supported,info} = await checkSupport();
    if (id!==serial || active || pending) return;
    available = supported;
    availability.textContent = info;
    render();
    if (startup && supported && !dialog.open) start.showModal();
    if (!supported && start.open) start.close();
    startup = false;
  }
  get('#retry').onclick = probe;
  xr.onclick = get('#start-vr').onclick = async () => {
    if (start.open) start.close();
    canvas.focus();
    if (active) return action('exit');
    if (!available || pending) return;
    ++serial;
    pending = true;
    render();
    const {supported,info} = await checkSupport();
    available = supported;
    availability.textContent = info;
    if (!supported || navigator.userActivation?.isActive === false) {
      pending = false;
      render();
      show(supported ? 'The browser needs a fresh click. Choose Enter VR again.' : info);
      return;
    }
    action('enter');
  };

  // Godot 4.8 registers inputs only from inputsourceschange, adding before
  // removing. A preconnected source or a same-hand replacement can be missed.
  // Reconcile the engine's slots with the live list after its event handler.
  function syncSources() {
    if (!session || session !== GodotWebXR.session) return;
    const slots = GodotWebXR.input_sources;
    const current = Array.from(session.inputSources);
    for (const source of slots) {
      if (source && !current.includes(source)) GodotWebXR.removeInputSource(source);
    }
    for (const source of current) {
      if (!slots.includes(source)) GodotWebXR.addInputSource(source);
    }
    // A single controller with no handedness gets a numbered tracker.
    const extra = slots.flatMap((source,i) =>
      i>=2 && source?.targetRayMode==='tracked-pointer' ? [i] : []);
    const right = slots[1] ? 1 : extra.shift() ?? 1;
    const left = slots[0] ? 0 : extra.shift() ?? 0;
    action('sources',left,right);
  }
  return {
    init(callback,hasInterface) {
      action = callback;
      enabled = hasInterface;
      navigator.xr?.addEventListener('devicechange',probe);
      window.addEventListener('focus',probe);
      document.addEventListener('visibilitychange',()=>{
        if (active) action('visibility');
        else if (!document.hidden) probe();
      });
      probe();
    },
    playBlocked(blocked) { get('#play-video').hidden = !blocked; },
    cameraHelp(message) { show(message,true); },
    requestPicker(open,cancel) {
      if (!active) return cancel();
      picker.hidden = false;
      const finish = callback => {
        picker.hidden = true;
        get('#choose').onclick = get('#cancel-picker').onclick = null;
        callback();
      };
      get('#choose').onclick = () => finish(open);
      get('#cancel-picker').onclick = () => finish(cancel);
    },
    tracking(left,right) {
      controllers.textContent = left && right ? 'Both controllers tracked' :
        left ? 'Left controller tracked' : right ? 'Right controller tracked' :
        'Waiting for controllers. Wake them and close any system overlay.';
    },
    visibility(state) {
      if (!active) {
        this.tracking(false,false);
        session = GodotWebXR.session;
        session.addEventListener('inputsourceschange',syncSources);
      }
      syncSources();
      pending = false;
      active = true;
      const hidden = state==='hidden' || (!state && document.hidden);
      status.textContent = hidden ? 'Headset view hidden' :
        state==='visible-blurred' ? 'VR system overlay active' : 'Viewing in headset';
      render();
      return !hidden;
    },
    finish(error) {
      if (!picker.hidden) get('#cancel-picker').click();
      session?.removeEventListener('inputsourceschange',syncSources);
      session = null;
      active = pending = false;
      render();
      canvas.focus();
      probe();
      if (error) show(error);
      else if (deferredHelp) show(deferredHelp,true);
      deferredHelp = '';
    }
  };
})();
