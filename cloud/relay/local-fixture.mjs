// Local-only Miniflare fixture for the JS and native client tests.
import {readFileSync} from 'node:fs';
import {fileURLToPath} from 'node:url';
import {Miniflare} from '../deploy/node_modules/miniflare/dist/src/index.js';

export function makeRelay(bindings = {}, outboundHandler, roomSource) {
  const env = {RELAY: {type: 'durable-object', worker: 'relay', exportName: 'RelayRoom'}};
  env.INDEX = {type:'durable-object', worker:'relay', exportName:'DeviceIndex'};
  for (const [name, value] of Object.entries(bindings)) env[name] = {type: 'json', value};
  const worker = {
    config: {
      name: 'relay',
      compatibilityDate: '2025-10-01',
      env,
      exports: {RelayRoom: {type: 'durable-object', storage: 'sqlite'}, DeviceIndex: {type:'durable-object', storage:'sqlite'}},
      manifest: {
        mainModule: 'index.mjs',
        modulesRoot: fileURLToPath(new URL('./', import.meta.url)),
        modules: {
          'index.mjs': {type: 'esm', contents: readFileSync(new URL('./index.mjs', import.meta.url), 'utf8')},
          'npc-network.mjs': {type: 'esm', contents: readFileSync(new URL('./npc-network.mjs', import.meta.url), 'utf8')},
          'device-index.mjs': {type:'esm', contents:readFileSync(new URL('./device-index.mjs', import.meta.url),'utf8')},
          'admin-input.mjs': {type:'esm', contents:readFileSync(new URL('./admin-input.mjs', import.meta.url),'utf8')},
          'audit.mjs': {type:'esm', contents:readFileSync(new URL('./audit.mjs', import.meta.url),'utf8')},
          'room.mjs': {type: 'esm', contents: roomSource ?? readFileSync(new URL('./room.mjs', import.meta.url), 'utf8')},
          'frames.mjs': {type: 'esm', contents: readFileSync(new URL('./frames.mjs', import.meta.url), 'utf8')},
        },
      },
    },
  };
  if (outboundHandler) worker.dev = {outboundService: {type: 'fetcher', handler: outboundHandler}};
  return new Miniflare({workers: [worker]});
}
