#!/usr/bin/env node
// Loopback-only integration fixture. Uses the actual LightMao TLS bridge,
// encrypted relay and voice protocol with synthetic data and no model account.
const { createServer } = require('node:http');
const { randomBytes, randomUUID } = require('node:crypto');
const { createRequire } = require('node:module');
const { join, resolve } = require('node:path');
const { once } = require('node:events');
const { writeFileSync } = require('node:fs');

const root = resolve(process.env.LIGHTMAO_DESKTOP || join(__dirname, '../../LightMao'));
const desktop = createRequire(join(root, 'package.json'));
const { startPhone } = desktop('./apps/desktop/phone.cjs');
const { internetPhone } = desktop('./apps/desktop/phone-internet.cjs');
const { phoneVoice } = desktop('./apps/desktop/phone-voice.cjs');
const { relay } = desktop('./deploy/phone-relay/server.cjs');
globalThis.sessionStorage = { getItem: key => key === 'lightmao.user' ? 'qa' : null };
const { require: ts } = desktop('tsx/cjs/api');
const { PhoneUploads } = ts('./apps/web/src/features/phone-uploads.ts', join(root, 'package.json'));
const host = '127.0.0.1';
const relayServer = relay(randomBytes(32));
const records = new Set();
const newline = '\n';
const guide = [
  '## 这周去海边', '',
  '我把行程分成了两天，留出了看日落和临时调整的时间。', '',
  '| 时间 | 周六 | 周日 |', '| :--- | :--- | :--- |',
  '| 上午 | 海岸步道 | 旧书店 |', '| 下午 | 灯塔日落 | 返程 |', '',
  '> 周六 17:40 前到灯塔，能赶上日落。', '',
  '详细路线在 [旅行清单](docs/旅行清单.md) 里。'
].join(newline);
const samples = require('./media.cjs')(root);
const media = new Map([
  ['docs/旅行清单.md', Buffer.from('# 旅行清单\n\n- 防晒霜与遮阳帽\n- 相机和充电器\n\n**出发** 前再确认天气。')],
  ['docs/notes.txt', Buffer.from('LightMao '.repeat(190000))],
]);

function fixture() {
  const projects = [{ id: 'travel', name: '海岛旅行' }, { id: 'studio', name: '设计工作室' }, { id: 'empty', name: '灵感笔记' }];
  const sessions = new Map([
    ['travel', [{ id: 't1', title: '周末的海边计划', status: 'completed', preview: '我把行程分成了两天，留出了看日落的时间。' },
      { id: 't2', title: '整理旅行照片', status: 'completed', preview: '按照拍摄日期和地点归档。' }]],
    ['studio', [{ id: 's1', title: '春季海报', status: 'completed', preview: '设计两套配色。' }]],
    ['empty', []],
  ]);
  const views = new Map();
  const batch = new PhoneUploads();
  let upload, preview, count = 0;
  const voice = phoneVoice(async () => ({ ticket: 'a'.repeat(43) }), 'https://example.invalid', ({ emit, mode }) => ({
    ready: Promise.resolve(),
    mute: value => emit({ type: 'status', text: value ? '已静音' : '正在听' }),
    audio: data => {
      emit({ type: 'user', text: '请整理本周的笔记', final: true });
      if (mode === 'chat') {
        emit({ type: 'assistant', text: '好的，想从哪里开始？' });
        emit({ type: 'audio', audio: Buffer.alloc(data.length) });
      }
    },
    cancel: () => emit({ type: 'interrupt' }), close() {},
  }));
  const newView = title => ({ title, status: 'completed', messages: [], tools: 0, older: false,
    run: '', progress: '', decision: null, mobileMedia: true });
  views.set('t1', { ...newView('周末的海边计划'), messages: [
    { role: 'user', text: '帮我安排一个轻松的海边周末。' },
    { role: 'assistant', text: guide, id: 'm1', files: [...media.keys()] }
  ]});
  views.set('t2', { ...newView('整理旅行照片'), messages: [
    { role: 'user', text: '看看整理好的素材。' },
    { role: 'assistant', text: '图片、文档和媒体样片已整理好。', id: 'm2', files: [...samples.keys()] }
  ]});
  views.set('s1', newView('春季海报'));
  views.set('t3', {
    ...newView('预算明细'), older: true,
    messages: Array.from({ length: 50 }, (_, i) => i % 2
        ? { role: 'assistant', text: '预算明细第 ' + ((i + 1) / 2) + ' 项，已计入本次行程。' }
        : { role: 'user', text: '继续核对下一项。' }),
  });

  async function dispatch(q) {
    const view = views.get(q.session);
    switch (q.action) {
      case 'projects': return { projects, mobileMedia: true };
      case 'sessions':
        if (q.cursor === 'next' && q.project === 'travel') return { sessions: [{ id: 't3', title: '预算明细', status: 'completed' }], cursor: '' };
        return { sessions: sessions.get(q.project), cursor: q.project === 'travel' ? 'next' : '' };
      case 'create': {
        const id = randomUUID();
        sessions.get(q.project).unshift({ id, title: '新会话', status: 'idle' });
        views.set(id, newView('新会话'));
        return { id };
      }
      case 'view':
        if (q.decisions !== '1' || q.files !== '1') return { error: '缺少能力标识' };
        return view || { error: '会话不存在' };
      case 'send': {
        if (!view || view.run) return { error: '会话不可用' };
        if (q.upload && (q.upload !== upload?.token || q.session !== upload.session)) return { error: '附件已过期' };
        view.messages.push({ role: 'user', text: q.prompt, attachments: q.upload ? upload.count : 0 });
        batch.clear();
        upload = null;
        view.title = q.prompt.slice(0, 16);
        for (const rows of sessions.values()) {
          const session = rows.find(entry => entry.id === q.session);
          if (session) session.title = view.title;
        }
        view.run = 'r' + (++count);
        view.status = 'running';
        view.tools = 2;
        view.progress = '';
        if (q.prompt !== 'stop') view.decision = { id: randomUUID(), question: '你想先看哪一份方案？', options: ['轻松游', '其他（请说明）', '深度游'] };
        else view.progress = '正在整理行程…';
        return { run: view.run };
      }
      case 'decision': {
        if (!view?.decision || view.run !== q.run || view.decision.id !== q.id) return { error: '该问题已回答' };
        const response = q.customText || view.decision.options[Number(q.index)];
        view.messages.push({ role: 'assistant', text: '已选择：' + response + '。' });
        Object.assign(view, { run: '', status: 'completed', decision: null });
        return { ok: true };
      }
      case 'stop': {
        const active = [...views.values()].find(v => v.run === q.run);
        if (!active) return { error: '任务已结束' };
        Object.assign(active, { run: '', status: 'cancelled', decision: null, progress: '' });
        return { ok: true };
      }
      case 'preview': {
        const data = q.session === 't1' && q.message === 'm1' ? media.get(q.path)
          : q.session === 't2' && q.message === 'm2' ? samples.get(q.path) : null;
        const offset = Number(q.offset);
        if (!data) return { error: '文件不可用' };
        if (!offset) preview = randomUUID();
        else if (preview !== q.token) return { error: '预览已过期' };
        return { data: data.subarray(offset, offset + 1536 * 1024).toString('base64'), size: data.length, offset, token: preview };
      }
      case 'upload': {
        const result = batch.append(q.session, q);
        upload = { session: q.session, token: result.token, count: Number(q.index) + 1 };
        return result;
      }
      case 'voice': return voice.handle(q);
      default: return { error: '不支持的操作' };
    }
  }
  return {
    dispatch: async q => {
      try { return await dispatch(q); } catch (error) { return { error: error.message }; }
    },
    close() { batch.clear(); voice.close(); }
  };
}

async function main() {
  relayServer.listen(0, host);
  await once(relayServer, 'listening');
  const base = 'http://' + host + ':' + relayServer.address().port;
  const server = createServer(async (request, response) => {
    const send = (status, body) => {
      response.writeHead(status, { 'Content-Type': 'application/json', 'Cache-Control': 'no-store' });
      response.end(JSON.stringify(body));
    };
    if (request.method !== 'POST' || request.headers.origin || !['/lan', '/internet'].includes(request.url)) return send(404, {});
    const model = fixture();
    try {
      let handle;
      const cleanup = () => { records.delete(handle); model.close(); };
      if (request.url === '/lan') {
        handle = await startPhone(host, model.dispatch, cleanup);
      } else {
        const { ticket } = await (await fetch(base + '/api/phone/v2/open', { method: 'POST' })).json();
        handle = await internetPhone(ticket, model.dispatch, (url, options) =>
          fetch(base + new URL(url).pathname, options), cleanup);
      }
      records.add(handle);
      send(200, { code: handle.status().code, relay: base + '/phone/v2/call' });
    } catch (error) {
      model.close();
      console.error(error.message);
      send(500, {});
    }
  });
  server.listen(0, host);
  await once(server, 'listening');
  writeFileSync(process.argv[2], String(server.address().port), { mode: 0o600 });
  process.on('SIGTERM', () => {
    for (const handle of records) handle.close();
    server.close();
    relayServer.close();
    process.exit(0);
  });
}
main().catch(error => { console.error(error); process.exit(1); });
