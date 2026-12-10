'use strict';
const { contextBridge, ipcRenderer, webUtils } = require('electron');

const CHANNELS = [
  'state:get', 'settings:set', 'dialog:folder', 'dialog:files', 'dialog:dirs', 'files:describe',
  'shell:openFolder', 'shell:showItem', 'shell:hotspot', 'shell:firewall', 'shell:startup', 'pair:resolve', 'offer:resolve',
  'transfer:cancel', 'transfer:retry', 'transfer:clear', 'history:clear', 'device:remove', 'device:rename',
  'send:phone', 'send:peer', 'outbox:remove', 'outbox:clear', 'peer:pair', 'peer:manual', 'qr:address', 'code:rotate', 'diag:run', 'diag:fix', 'shell:network', 'chat:sendText', 'chat:sendFiles', 'chat:sendImage', 'chat:delete', 'chat:clear', 'chat:read', 'shell:openUrl', 'update:check', 'update:install', 'ls:clearMessages', 'ls:send', 'ls:sendText', 'ls:scan', 'ls:add', 'ls:pin', 'share:start', 'share:stop', 'share:decide',
];

contextBridge.exposeInMainWorld('lf', {
  call: async (channel, ...args) => {
    if (!CHANNELS.includes(channel)) throw new Error('blocked channel');
    const r = await ipcRenderer.invoke(channel, ...args);
    if (!r.ok) throw new Error(r.error);
    return r.data;
  },
  onState: (cb) => ipcRenderer.on('state', (_e, s) => cb(s)),
  onNav: (cb) => ipcRenderer.on('nav', (_e, v) => cb(v)),
  onToast: (cb) => ipcRenderer.on('toast', (_e, t) => cb(t)),
  pathsFromFiles: (files) => [...files].map((f) => webUtils.getPathForFile(f)).filter(Boolean),
});
