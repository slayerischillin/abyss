const { contextBridge, ipcRenderer } = require('electron');
contextBridge.exposeInMainWorld('abyssWin', {
  min: () => ipcRenderer.send('win', 'min'),
  max: () => ipcRenderer.send('win', 'max'),
  close: () => ipcRenderer.send('win', 'close'),
  setup: () => ipcRenderer.invoke('setup-get'),
  mini: (on, size) => ipcRenderer.send('mini', !!on, size || 'bar'),
  signin: k => ipcRenderer.invoke('signin', k),
  signout: k => ipcRenderer.invoke('signout', k),
  signinStatus: () => ipcRenderer.invoke('signin-status'),
  onState: fn => ipcRenderer.on('win-state', (_, s) => fn(s)),
  rpc: msg => ipcRenderer.send('rpc', msg),
  upd: {
    get: () => ipcRenderer.invoke('upd-get'),
    set: f => ipcRenderer.invoke('upd-set', f),
    check: () => ipcRenderer.send('upd-check'),
    apply: () => ipcRenderer.send('upd-apply'),
    reset: () => ipcRenderer.send('upd-reset'),
    on: fn => ipcRenderer.on('update', (_, s) => fn(s))
  }
});
