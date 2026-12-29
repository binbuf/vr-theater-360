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
    </style>
    <strong role="status" hidden></strong>
    <button id="xr" class="primary" hidden>Enter VR</button>
    <button id="help" aria-haspopup="dialog">Help</button>
    <dialog aria-labelledby="help-title">
      <header><h2 id="help-title">Player help</h2><button id="dismiss">Close</button></header>
      <p id="problem" role="alert" hidden></p>
      <section id="headset">
        <h3>VR headset</h3>
        <p id="availability" role="status"></p>
        <p>Open your media first. Choose <b>Enter VR</b> and allow the browser’s VR request. Use the headset’s system menu or <b>Exit VR</b> on the monitor to return.</p>
        <button id="retry">Check again</button>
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
  const xr = get('#xr'), help = get('#help'), dialog = get('dialog');
  const status = get('strong'), availability = get('#availability');
  const canvas = document.getElementById('canvas');
  const edge = /Edg\//.test(navigator.userAgent);
  get('#angle').textContent = (edge ? 'edge' : 'chrome')+'://flags/#use-angle';

  let available = false, active = false, pending = false, serial = 0;
  let enabled = false, action, deferredHelp = '';
  function show(message='', camera=false) {
    if (active || pending) {
      deferredHelp = message;
      return;
    }
    get('#problem').textContent = message;
    get('#problem').hidden = !message;
    get('#help-title').textContent = camera ? 'Camera playback help' : 'Player help';
    get('#headset').hidden = camera;
    get('#camera-help').hidden = !camera && !!message;
    if (document.pointerLockElement) document.exitPointerLock();
    if (!dialog.open) dialog.showModal();
    dialog.scrollTop = 0;
  }
  get('#dismiss').onclick = () => dialog.close();
  dialog.onclose = () => canvas.focus();
  dialog.onkeydown = event => event.stopPropagation();
  help.onclick = () => show();

  function render() {
    root.classList.toggle('active',active);
    help.hidden = active || pending;
    status.hidden = !active;
    xr.hidden = !available && !active && !pending;
    xr.disabled = pending;
    xr.textContent = active ? 'Exit VR' : pending ? 'Starting VR…' : 'Enter VR';
  }
  async function probe() {
    if (pending || active) return;
    const id = ++serial;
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
    if (id!==serial || active || pending) return;
    available = supported;
    availability.textContent = info;
    render();
  }
  get('#retry').onclick = probe;
  xr.onclick = () => {
    canvas.focus();
    if (active) return action('exit');
    if (!available || pending) return;
    ++serial;
    pending = true;
    render();
    // Keep the browser's transient user activation through initialize().
    action('enter');
  };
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
    cameraHelp(message) { show(message,true); },
    visibility(state) {
      pending = false;
      active = true;
      const hidden = state==='hidden' || (!state && document.hidden);
      status.textContent = hidden ? 'Headset view hidden' :
        state==='visible-blurred' ? 'VR system overlay active' : 'Viewing in headset';
      render();
      return !hidden;
    },
    finish(error) {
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
