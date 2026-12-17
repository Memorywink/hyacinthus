// 云端账号：注册 / 登录 / 登出 / 当前账号。
// 注册时在主机云端为该账号新建一个独立的容器实例（数据目录 + 元数据，可选真实 docker 容器）保存数据。
//
// 由 server.mjs 在处理请求前调用 handleAuth(...)；不依赖外部 npm 包。
import crypto from 'node:crypto';
import fs from 'node:fs';
import path from 'node:path';
import {spawn} from 'node:child_process';

const USERNAME_RE = /^[A-Za-z0-9_]{4,20}$/;
const PASSWORD_RE = /^(?=.*[A-Za-z])(?=.*\d)\S{6,20}$/;

function send(res, json, status, body) {
  return json(res, status, body);
}

function hashPassword(password, saltHex) {
  return crypto.scryptSync(String(password), Buffer.from(saltHex, 'hex'), 32).toString('hex');
}

function verifyPassword(password, account) {
  try {
    const actual = Buffer.from(hashPassword(password, account.salt), 'hex');
    const expected = Buffer.from(account.hash, 'hex');
    return actual.length === expected.length && crypto.timingSafeEqual(actual, expected);
  } catch {
    return false;
  }
}

/** 兼容旧 store.json：启动时补齐账号/容器/会话字段。 */
export function ensureAuthStore(store) {
  if (!store.accounts || typeof store.accounts !== 'object') store.accounts = {};
  if (!store.containers || typeof store.containers !== 'object') store.containers = {};
  if (!store.authSessions || typeof store.authSessions !== 'object') store.authSessions = {};
}

/** 为账号创建一个新的云端容器实例。 */
function createContainer(store, saveStore, DATA_DIR, username) {
  const id = 'ct-' + crypto.randomBytes(6).toString('hex');
  const dir = path.join(DATA_DIR, 'containers', id);
  fs.mkdirSync(dir, {recursive: true, mode: 0o700});
  const container = {
    id,
    owner: username,
    name: 'hy-' + id,
    image: process.env.CLOUD_CONTAINER_IMAGE || 'hyacinthus/container:16.5',
    engine: 'builtin',
    status: 'running',
    createdAt: Date.now(),
    dir,
  };
  // 配置了 CLOUD_CONTAINER_IMAGE 且主机有 docker 时，额外拉起真实容器；失败则回退为内置隔离目录。
  // 注意：docker run 放到后台异步执行，注册请求必须立即返回，否则客户端会超时。
  if (process.env.CLOUD_CONTAINER_IMAGE) {
    try {
      const args = ['run', '-d', '--name', container.name,
        '--label', `hyacinthus.account=${username}`,
        '--label', `hyacinthus.container=${id}`,
        '--memory', process.env.CLOUD_CONTAINER_MEMORY || '256m',
        '--network', 'none',
        container.image, 'sleep', 'infinity'];
      const child = spawn('docker', args, {detached: true, stdio: 'ignore'});
      child.unref();
      container.status = 'starting';
      child.on('error', (e) => {
        console.error(`[auth] docker 容器启动失败，保持内置容器: ${e.message}`);
        container.engine = 'builtin';
        container.status = 'running';
        saveStore();
      });
      child.on('exit', (code) => {
        if (code === 0) {
          container.engine = 'docker';
          container.status = 'running';
          console.log(`[auth] docker 容器已启动: ${container.name}`);
        } else {
          container.engine = 'builtin';
          container.status = 'running';
        }
        try { fs.writeFileSync(path.join(dir, 'meta.json'), JSON.stringify(container, null, 2), {mode: 0o600}); } catch {}
        saveStore();
      });
    } catch (e) {
      console.error(`[auth] docker 容器创建失败，回退内置容器: ${e.message}`);
    }
  }
  fs.writeFileSync(path.join(dir, 'meta.json'), JSON.stringify(container, null, 2), {mode: 0o600});
  store.containers[id] = container;
  saveStore();
  return container;
}

function containerView(c) {
  return {id: c.id, name: c.name, image: c.image, engine: c.engine, status: c.status, createdAt: c.createdAt};
}

function newSession(store, username) {
  const token = crypto.randomBytes(24).toString('base64url');
  store.authSessions[token] = {username, createdAt: Date.now()};
  // 清理 30 天前的会话
  const cutoff = Date.now() - 30 * 24 * 3600 * 1000;
  for (const [t, s] of Object.entries(store.authSessions)) {
    if (!s || s.createdAt < cutoff) delete store.authSessions[t];
  }
  return token;
}

/** 处理 /api/auth/* 请求；命中返回 true（已写出响应），否则返回 false。 */
export async function handleAuth(req, res, url, ctx) {
  const {store, saveStore, readJson, json, DATA_DIR} = ctx;
  const p = url.pathname;
  if (!p.startsWith('/api/auth/')) return false;
  ensureAuthStore(store);

  if (req.method === 'POST' && p === '/api/auth/register') {
    let body;
    try { body = await readJson(req); } catch { send(res, json, 400, {code: 400, msg: '请求无效'}); return true; }
    const username = String(body.username || '').trim();
    const password = String(body.password || '');
    if (!USERNAME_RE.test(username)) {
      send(res, json, 400, {code: 400, msg: '账号需为 4-20 位字母、数字或下划线'});
      return true;
    }
    if (!PASSWORD_RE.test(password)) {
      send(res, json, 400, {code: 400, msg: '密码需为 6-20 位，且同时包含字母和数字'});
      return true;
    }
    if (store.accounts[username]) {
      // 模糊提示，降低账号遍历风险
      send(res, json, 409, {code: 409, msg: '该账号暂不可用，请更换一个'});
      return true;
    }
    const salt = crypto.randomBytes(16).toString('hex');
    const account = {
      username,
      salt,
      hash: hashPassword(password, salt),
      containerId: '',
      createdAt: Date.now(),
    };
    store.accounts[username] = account;
    saveStore();
    try {
      const container = createContainer(store, saveStore, DATA_DIR, username);
      account.containerId = container.id;
      const token = newSession(store, username);
      account.lastLoginAt = Date.now();
      saveStore();
      console.log(`[auth] register user=${username} container=${container.id} engine=${container.engine}`);
      send(res, json, 200, {code: 0, msg: 'OK', username, token, container: containerView(container)});
    } catch (e) {
      delete store.accounts[username];
      saveStore();
      console.error('[auth] register failed:', e);
      send(res, json, 500, {code: 500, msg: '注册失败，请稍后再试'});
    }
    return true;
  }

  if (req.method === 'POST' && p === '/api/auth/login') {
    let body;
    try { body = await readJson(req); } catch { send(res, json, 400, {code: 400, msg: '请求无效'}); return true; }
    const username = String(body.username || '').trim();
    const password = String(body.password || '');
    const account = store.accounts[username];
    if (!account || !verifyPassword(password, account)) {
      send(res, json, 401, {code: 401, msg: '账号或密码错误'});
      return true;
    }
    const container = store.containers[account.containerId] || null;
    if (!container) {
      send(res, json, 409, {code: 409, msg: '账号容器不存在，请重新注册'});
      return true;
    }
    account.lastLoginAt = Date.now();
    const token = newSession(store, username);
    saveStore();
    send(res, json, 200, {code: 0, msg: 'OK', username, token, container: containerView(container)});
    return true;
  }

  if (req.method === 'GET' && p === '/api/auth/me') {
    const token = String(req.headers['x-account-token'] || '');
    const session = store.authSessions[token];
    const account = session && store.accounts[session.username];
    if (!account) {
      send(res, json, 401, {code: 401, msg: '未登录或登录已过期'});
      return true;
    }
    const container = store.containers[account.containerId] || null;
    send(res, json, 200, {code: 0, username: account.username, container: container ? containerView(container) : null});
    return true;
  }

  if (req.method === 'POST' && p === '/api/auth/logout') {
    const token = String(req.headers['x-account-token'] || '');
    if (token) delete store.authSessions[token];
    saveStore();
    send(res, json, 200, {code: 0, msg: 'OK'});
    return true;
  }

  return false;
}
