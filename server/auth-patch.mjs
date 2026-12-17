#!/usr/bin/env node
// 幂等补丁：把 auth.mjs 接入 server.mjs（挂载 /api/auth/* 路由并持久化账号/容器数据）。
// 由 .github/workflows/server-auth-patch.yml 在 CI 中运行后提交；也可本地手动执行：node server/auth-patch.mjs
import fs from 'node:fs';
import path from 'node:path';
import {fileURLToPath} from 'node:url';

const dir = path.dirname(fileURLToPath(import.meta.url));
const file = path.join(dir, 'server.mjs');
let src = fs.readFileSync(file, 'utf8');
let changed = 0;

function mustReplace(from, to, label) {
  if (src.includes(to)) return; // 已打过
  if (!src.includes(from)) throw new Error(`patch anchor not found: ${label}`);
  src = src.replace(from, to);
  changed++;
}

// 1) import
mustReplace(
  "import {createGateway} from './ai/gateway.mjs';",
  "import {createGateway} from './ai/gateway.mjs';\nimport {handleAuth, ensureAuthStore} from './auth.mjs';",
  'import');

// 2) 持久化字段：loadStore 只保留已知字段，这里补上账号/容器/会话
mustReplace(
  "      resetAt: parsed.resetAt || {},\n    };",
  "      resetAt: parsed.resetAt || {},\n      // 云端账号、容器实例与登录会话（auth.mjs）\n      accounts: parsed.accounts || {},\n      containers: parsed.containers || {},\n      authSessions: parsed.authSessions || {},\n    };",
  'loadStore');

// 3) 启动时补齐字段
mustReplace(
  "const store = loadStore();",
  "const store = loadStore();\nensureAuthStore(store);",
  'store init');

// 4) 请求入口挂载 /api/auth/*
mustReplace(
  "  try {\n    if (req.method === 'GET' && url.pathname === '/health') {",
  "  try {\n    if (await handleAuth(req, res, url, {store, saveStore, readJson, json, DATA_DIR})) return;\n    if (req.method === 'GET' && url.pathname === '/health') {",
  'router');

if (changed > 0) {
  fs.writeFileSync(file, src);
  console.log(`server.mjs patched (${changed} hunks)`);
} else {
  console.log('server.mjs already patched');
}
