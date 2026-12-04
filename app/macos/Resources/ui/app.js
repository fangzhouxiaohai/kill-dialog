'use strict';

/* ───────── 桥 ───────── */
const bridge = {
  n: 0, cb: {},
  call(m, p) {
    return new Promise((res, rej) => {
      if (!window.webkit || !window.webkit.messageHandlers.kd) { res({}); return; }
      const id = ++this.n;
      this.cb[id] = res;
      window.webkit.messageHandlers.kd.postMessage({ m: m, p: p || {}, id: id });
      setTimeout(() => { if (this.cb[id]) { delete this.cb[id]; res({}); } }, 15000);
    });
  },
  _r(id, data) { const f = this.cb[id]; if (f) { delete this.cb[id]; f(data); } },
  _e(name, payload) { onEvent(name, payload); }
};
window.kd = bridge;

/* ───────── 状态 ───────── */
const S = { page: 'overview', boot: {}, cfg: {}, stats: {}, logs: [], rules: [], apps: [], probe: null, hiddenSug: {} };

const $ = (s) => document.querySelector(s);
const h = (s) => String(s == null ? '' : s).replace(/[&<>"]/g, (c) => ({ '&': '&amp;', '<': '&lt;', '>': '&gt;', '"': '&quot;' }[c]));
const ic = (n, sz = 16) => `<svg class="i" viewBox="0 0 24 24" style="width:${sz}px;height:${sz}px"><use href="#i-${n}"/></svg>`;
const hhmm = (ts) => { const d = new Date(ts * 1000); return `${String(d.getHours()).padStart(2, '0')}:${String(d.getMinutes()).padStart(2, '0')}`; };
const num = (v) => (v == null ? 0 : v);

const VERDICT_LABEL = { auto: '自动关闭', suggest: '建议', ignore: '忽略', neverTouch: '硬保护', userInitiated: '用户触发', outOfScope: '范围外' };

/* ───────── 启动 ───────── */
(async function boot() {
  S.boot = await bridge.call('bootstrap');
  S.page = S.boot.initialPage || S.page;
  S.cfg = S.boot.config || {};
  S.stats = S.boot.stats || {};
  S.logs = S.boot.logs || [];
  S.rules = S.boot.rules || [];
  $('#ver').textContent = (S.boot.version || '0.2.2') + ' · macOS';
  renderChrome();
  await route(S.page);
  $('#nav').addEventListener('click', (e) => {
    const a = e.target.closest('a[data-page]'); if (!a) return;
    route(a.dataset.page);
  });
  $('#btn-pause').addEventListener('click', async () => {
    const paused = !(S.cfg.paused);
    await bridge.call('pause', { minutes: paused ? 30 : 0 });
    S.boot.config = (await bridge.call('bootstrap')).config;
    S.cfg = S.boot.config; renderChrome();
  });
  $('#perm').addEventListener('click', () => { if (S.boot.trusted === false) bridge.call('open.permission'); });
  document.addEventListener('keydown', (e) => {
    if (e.key === 'Escape') { closeProbe(); closeCapture(); }
    if ((e.metaKey || e.ctrlKey) && e.key >= '1' && e.key <= '5') {
      const pages = ['overview', 'rules', 'logs', 'apps', 'settings'];
      route(pages[+e.key - 1]); e.preventDefault();
    }
  });
  setInterval(async () => {
    if (document.hidden) return;
    const st = await bridge.call('stats'); if (st) { S.stats = st; if (S.page === 'overview') renderOverview(); }
  }, 4000);
})();

/* ───────── 外壳 ───────── */
function renderChrome() {
  const c = S.cfg || {};
  const paused = !!c.paused;
  const mode = c.mode || 'shadow';
  const st = S.stats || {};
  const dot = $('#dot');
  const trusted = S.boot.trusted;
  dot.className = 'pulse' + (!trusted || paused ? ' off' : (mode === 'auto' ? '' : ' warn'));
  $('#state-text').textContent = typeof trusted !== 'boolean' ? '正在检查权限' : !trusted ? '桌面监视未启动' : paused ? '已暂停' : (mode === 'auto' ? '保护中' : (mode === 'shadow' ? '观察模式' : '未启用'));
  $('#state-sub').textContent = paused ? '暂停期间不做任何动作' : `今日已关闭 ${num(st.today)} 个`;
  $('#btn-pause').innerHTML = paused
    ? `${ic('u-check', 12)}恢复监视`
    : `<svg class="i" viewBox="0 0 24 24" style="width:12px;height:12px"><use href="#i-pause"/></svg>暂停 30 分钟`;
  $('#cnt-rules').textContent = num(st.rules);
  $('#cnt-logs').textContent = num(S.logs.length);
  renderPermBar(trusted);
  $('#perm').innerHTML = typeof trusted !== 'boolean' ? '正在检查权限…' : trusted
    ? `<span class="ok">✓</span>辅助功能已授权`
    : `<span class="ok" style="color:var(--amber)">!</span>点击授权辅助功能`;
  document.querySelectorAll('#nav a[data-page]').forEach(a => a.classList.toggle('on', a.dataset.page === S.page));
}

function renderPermBar(trusted) {
  const bar = $('#permbar');
  if (!bar) return;
  if (trusted !== false) { bar.classList.add('hidden'); bar.replaceChildren(); return; }
  if (!bar.classList.contains('hidden') && bar.querySelector('[data-perm="refresh"]')) return;
  bar.classList.remove('hidden');
  bar.innerHTML = `<svg class="i" viewBox="0 0 24 24" style="color:#E8C07F"><use href="#i-alert"/></svg>
    <div class="txt"><b>桌面弹窗检测需要辅助功能权限</b></div>
    <div class="act"><button class="b-mini solid" data-perm="open">打开辅助功能设置</button>
      <button class="b-mini" data-perm="refresh">重新检查</button></div>`;
  bar.querySelector('[data-perm="open"]').onclick = () => bridge.call('open.permission');
  bar.querySelector('[data-perm="refresh"]').onclick = async event => {
    const button = event.currentTarget;
    if (button.disabled) return;
    button.disabled = true;
    try {
      const status = await bridge.call('permission.refresh');
      applyPermission(status);
    } finally { button.disabled = false; }
  };
}

async function route(page) {
  S.page = page;
  document.querySelectorAll('#nav a[data-page]').forEach(a => a.classList.toggle('on', a.dataset.page === page));
  if (page === 'overview') await refreshStats();
  if (page === 'rules') S.rules = (await bridge.call('rules.list')).items || [];
  if (page === 'logs') S.logs = (await bridge.call('logs', { filter: S.logFilter || 'all' })).items || [];
  if (page === 'apps') S.apps = (await bridge.call('apps.list')).apps || [];
  renderChrome();
  const main = $('#main');
  if (page === 'overview') renderOverview();
  else if (page === 'rules') renderRules();
  else if (page === 'logs') renderLogs();
  else if (page === 'apps') renderApps();
  else if (page === 'settings') renderSettings();
  main.scrollTop = 0;
}

async function refreshStats() {
  const st = await bridge.call('stats'); if (st) S.stats = st;
  const r = await bridge.call('logs', { filter: 'all' }); if (r.items) S.logs = r.items;
}
function bootstrap2() { return bridge.call('bootstrap'); }

/* ───────── 概览 ───────── */
function renderOverview() {
  const st = S.stats || {};
  const cfg = S.cfg || {};
  const shadow = (cfg.mode || 'shadow') === 'shadow';
  const perDay = st.perDay || [0, 0, 0, 0, 0, 0, 0];
  const maxDay = Math.max(1, ...perDay);
  const names = ['周二', '周三', '周四', '周五', '周六', '周日', '今天'];
  const byCat = st.byCat || {};
  const catRows = Object.entries(byCat).sort((a, b) => b[1] - a[1]).slice(0, 4);
  const sugs = (S.boot.suggestions || []).filter(s => !S.hiddenSug[s.id]).slice(0, 3);
  const recent = (S.logs || []).filter(l => l.verdict !== 'ignore').slice(0, 9);

  $('#main').innerHTML = `
    <div class="ph">
      <h1>概览</h1><span class="sub">实时监视中 · ${cfg.paused ? '已暂停' : '事件驱动'}</span>
      <div class="right">
        <div class="seg"><span class="on">今日</span><span>7 天</span><span>30 天</span></div>
        <button class="btn gho" data-act="capture">${ic('cam')}一键截取<span class="kbd">⌘⇧S</span></button>
        <button class="btn pri" data-act="probe">${ic('radar')}一键探测<span class="kbd">⌘⇧P</span></button>
      </div>
    </div>

    ${shadow ? `<div class="banner">
      ${ic('eye', 16).replace('class="i"', 'class="i" style="color:#E8C07F"')}
      <div class="txt"><b>观察模式</b> · 今天本可关闭 <b class="num">${num(st.shadowable)}</b> 个弹窗，现在只记录不动作。</div>
      <div class="act"><button class="b-mini solid" data-act="goauto">开始自动关闭</button>
      <button class="b-mini" data-act="keepshdow">继续观察</button></div></div>` : ''}

    <div class="stats">
      <div class="stat"><div class="k">今日已关闭</div><div class="v num">${num(st.today)}</div>
        <div class="d">本周 ${num(st.week)} 个</div>
        <svg class="spark" viewBox="0 0 56 22"><polyline points="0,18 8,14 16,16 24,9 32,12 40,6 48,9 56,4" fill="none" stroke="#35B08A" stroke-width="1.6"/></svg></div>
      <div class="stat"><div class="k">本可关闭（观察）</div><div class="v num">${num(st.shadowable)}</div>
        <div class="d">${shadow ? '切到自动关闭即可生效' : '已被自动处理'}</div></div>
      <div class="stat"><div class="k">自动关闭名单</div><div class="v num">${num(st.rules)}</div>
        <div class="d">其中 <span class="up">${num(st.rulesOn)}</span> 条生效中</div></div>
      <div class="stat"><div class="k">硬保护拦截</div><div class="v num">${num(st.blocked)}</div>
        <div class="d">系统/权限类，永不处理</div></div>
    </div>

    <div class="cols">
      <div class="card">
        <div class="ch"><span class="t">近 7 天关闭</span>
          <span class="s">共 ${num(st.week)} 个${st.avgLatency ? ' · 平均延迟 ' + st.avgLatency + 'ms' : ''}</span></div>
        <div class="bars">${perDay.map((v, i) => `
          <div class="bar ${i === 5 || i === 4 ? 'dim' : ''}">
            <div class="b" style="height:${Math.max(4, Math.round(v / maxDay * 88))}px"></div>
            <span class="x">${names[i]}</span></div>`).join('')}</div>
        <div class="legend">${catRows.length ? catRows.map(([k, v], i) => `
          <span><span class="dotx" style="background:${['#35B08A', '#4E9E86', '#3F7C8C', '#6B7483'][i]}"></span>${h(k)}<b class="num">${v}</b></span>`).join('')
      : '<span>还没有数据：开启自动关闭或点一次「一键探测」</span>'}</div>
      </div>

      <div class="card">
        <div class="ch"><span class="t">待确认建议</span><span class="chip w">${sugs.length}</span>
          <span class="r">阈值 0.60–0.85</span></div>
        ${sugs.length ? `<div class="sug">${sugs.map(s => `
          <div class="srow"><div class="thumb"><i></i><i></i><i></i></div>
            <div class="meta"><div class="nm">${h(s.title || s.text || '（无标题）')}</div>
              <div class="sb">${h(s.appName)} · ${h(s.category)}</div></div>
            <div class="acts"><button class="mini a" data-act="sug-add" data-id="${s.id}">加入名单</button>
              <button class="mini" data-act="sug-ignore" data-id="${s.id}">忽略</button></div></div>`).join('')}</div>`
      : `<div class="empty" style="padding:26px 6px"><div class="d">暂无需要你拍板的弹窗。<br>置信度不足的会先落到这里。</div></div>`}
      </div>
    </div>

    <div class="tbl logs">
      <div class="trow hd"><span>时间</span><span>应用</span><span>内容摘要</span><span>分类</span><span>判定依据</span><span>耗时</span><span></span></div>
      ${recent.length ? recent.map(rowLog).join('') : `<div class="empty" style="padding:34px"><div class="t">今天还没有记录到弹窗</div>
        <div class="d">事件驱动监听已开启，弹窗一出现就会出现在这里。</div></div>`}
    </div>`;
  wireOverview();
}

function rowLog(l) {
  const v = l.verdict;
  const chip = v === 'auto' ? '<span class="chip a">自动关闭</span>'
    : v === 'neverTouch' ? '<span class="chip l">硬保护</span>'
      : v === 'userInitiated' ? '<span class="chip">用户触发</span>'
        : v === 'suggest' ? '<span class="chip w">建议</span>' : '<span class="chip">—</span>';
  return `<div class="trow rw">
    <span class="dim num">${hhmm(l.ts)}</span>
    <span class="cell">${h(l.appName)}</span>
    <span class="cell">${h(l.title || l.text || '—')}</span>
    <span>${chip}</span>
    <span class="cell dim">${h(l.reason || '')}</span>
    <span class="dim num">${l.latencyMs ? l.latencyMs + 'ms' : '—'}</span>
    <span>${l.acted && l.ok ? `<span class="link" data-act="undo" data-id="${l.id}">撤销</span>` : '<span class="dim">—</span>'}</span>
  </div>`;
}

function wireOverview() {
  $('#main').querySelectorAll('[data-act]').forEach(el => {
    el.addEventListener('click', async () => {
      const a = el.dataset.act;
      if (a === 'probe') { const r = await bridge.call('probe.run'); if (r && r.items) showProbe(r); else toast('需要辅助功能权限'); }
      if (a === 'capture') bridge.call('capture.begin');
      if (a === 'goauto') { await bridge.call('config.set', { mode: 'auto' }); S.boot = await bootstrap2(); S.cfg = S.boot.config; renderChrome(); renderOverview(); toast('已切换到自动关闭'); }
      if (a === 'keepshdow') toast('继续观察。随时可以点顶部横幅切换。');
      if (a === 'sug-add') {
        const s = (S.boot.suggestions || []).find(x => x.id === el.dataset.id);
        if (s) {
          await bridge.call('rules.add', { bundleId: s.bundleId, title: '建议：' + (s.title || s.text || '').slice(0, 18), textContains: (s.text || '').slice(0, 16), category: 'marketing', source: 'user_probe' });
          S.hiddenSug[s.id] = 1; toast('已加入自动关闭名单'); renderOverview();
        }
      }
      if (a === 'sug-ignore') { S.hiddenSug[el.dataset.id] = 1; renderOverview(); }
    });
  });
}

/* ───────── 名单 ───────── */
function renderRules() {
  const q = (S.ruleQuery || '').toLowerCase();
  const list = (S.rules || []).filter(r => !q || (r.title + r.bundleId + r.textContains).toLowerCase().includes(q));
  $('#main').innerHTML = `
    <div class="ph"><h1>自动关闭名单</h1>
      <span class="sub">共 ${S.rules.length} 条 · 生效 ${S.rules.filter(r => r.enabled).length} 条</span>
      <div class="right">
        <button class="btn gho" data-act="image-import">导入截图</button>
        <button class="btn gho" data-act="capture">${ic('cam')}截取登记</button>
        <button class="btn pri" data-act="probe">${ic('radar')}探测并登记</button>
      </div></div>
    <div class="toolbar">
      <input class="search" id="rule-q" placeholder="搜索名称 / 应用 / 文案…" value="${h(S.ruleQuery || '')}">
      <span class="dim" style="font-size:11px">规则来自「一键探测」「一键截取」或内置；停用不会删除。</span>
    </div>
    <div class="list">
      <div class="rule" style="background:#12161B;color:var(--text3);font-size:10.5px;height:31px">
        <span></span><span></span><span>名称</span><span>作用域</span><span>分类</span><span>来源</span><span>命中</span><span>操作</span></div>
      ${list.length ? list.map(r => `
        <div class="rule" data-id="${r.id}">
          <span></span>
          <div class="thumb"><i></i><i></i><i></i></div>
          <span class="nm">${h(r.title)}</span>
          <span class="dim cell">${h(r.bundleId || r.scope)}</span>
          <span><span class="chip">${h(catZh(r.category))}</span></span>
          <span class="dim">${r.source === 'user_capture' ? '截取' : r.source === 'user_probe' ? '探测' : '内置'}</span>
          <span class="dim num">${num(r.hits)} 次</span>
          <span style="display:flex;gap:8px;align-items:center">
            <span class="sw ${r.enabled ? 'on' : ''}" data-act="toggle" data-id="${r.id}"><i></i></span>
            <span class="link" data-act="del" data-id="${r.id}">删除</span>
          </span>
        </div>`).join('')
      : `<div class="empty"><div class="t">还没有规则</div>
          <div class="d">用 ⌘⇧P 探测屏幕上的弹窗批量登记，<br>或用 ⌘⇧S 框选一个区域精确登记。</div>
          <div class="row"><button class="btn pri" data-act="probe">一键探测</button>
          <button class="btn" data-act="capture">一键截取</button></div></div>`}
    </div>`;
  const input = $('#rule-q');
  input.addEventListener('input', () => { S.ruleQuery = input.value; renderRules(); input.focus(); });
  $('#main').querySelectorAll('[data-act]').forEach(el => el.addEventListener('click', async (e) => {
    const a = el.dataset.act, id = el.dataset.id;
    if (a === 'toggle') { const r = S.rules.find(x => x.id === id); await bridge.call('rules.toggle', { id, enabled: !r.enabled }); r.enabled = !r.enabled; renderRules(); }
    if (a === 'del') { await bridge.call('rules.remove', { id }); S.rules = S.rules.filter(x => x.id !== id); renderRules(); toast('已删除该规则'); }
    if (a === 'probe') { const r = await bridge.call('probe.run'); if (r && r.items) showProbe(r); else toast('需要辅助功能权限'); }
    if (a === "image-import") bridge.call("capture.import");
    if (a === 'capture') bridge.call('capture.begin');
  }));
}

function catZh(id) {
  return ({ marketing: '营销广告', appPromotion: '客户端推广', membershipUpsell: '会员升级', cookieConsent: 'Cookie 同意', onboardingTour: '教程引导', proactiveChat: '客服邀约', notificationAsk: '通知授权', surveyFeedback: '调研评分', newsletterSignup: '邮件订阅', accountInvitation: '登录或注册邀请', regionSuggestion: '网站地区或语言建议', browserTranslation: '已弹出的浏览器翻译面板', browserSavePassword: '已弹出的保存或更新密码提示', browserPromotion: '设为默认浏览器推荐' })[id] || id;
}

/* ───────── 日志 ───────── */
function renderLogs() {
  const f = S.logFilter || 'all';
  const filters = [['all', '全部'], ['closed', '已关闭'], ['shadow', '本可关闭'], ['suggest', '建议'], ['blocked', '硬保护']];
  $('#main').innerHTML = `
    <div class="ph"><h1>事件日志</h1><span class="sub">${S.logs.length} 条 · 最近在前 · 全部本地</span>
      <div class="right"><button class="btn gho" data-act="openData">打开数据目录</button></div></div>
    <div class="toolbar">${filters.map(([k, t]) => `<button class="btn ${k === f ? 'pri' : 'gho'}" data-act="filter" data-k="${k}">${t}</button>`).join('')}</div>
    <div class="tbl logs">
      <div class="trow hd"><span>时间</span><span>应用</span><span>内容摘要</span><span>判定</span><span>依据</span><span>耗时</span><span></span></div>
      ${S.logs.length ? S.logs.map(rowLog).join('') :
      `<div class="empty"><div class="t">这个筛选下还没有记录</div><div class="d">弹窗出现后会自动出现在这里（观察模式也会记录）。</div></div>`}
    </div>`;
  $('#main').querySelectorAll('[data-act]').forEach(el => el.addEventListener('click', async () => {
    const a = el.dataset.act;
    if (a === 'filter') { S.logFilter = el.dataset.k; await route('logs'); }
    if (a === 'openData') bridge.call('open.dataDir');
  }));
}

/* ───────── 应用与站点 ───────── */
function renderApps() {
  const enabledMap = (S.cfg.appEnabled || {});
  $('#main').innerHTML = `
    <div class="ph"><h1>应用与站点</h1><span class="sub">按应用分别控制 · 关闭开关即加入保护名单</span></div>
    <div class="group">
      <div class="gh">策略</div>
      <div class="grow"><div class="l">全屏应用期间暂停<div class="d">玩游戏/看视频/演示时不做任何动作，避免误伤与打扰。</div></div>
        <span class="sw ${S.cfg.pauseInFullscreen ? 'on' : ''}" data-act="fullscreen"><i></i></span></div>
      <div class="grow"><div class="l">屏幕共享 / 录屏期间暂停<div class="d">会议中不替你关东西（M2 起独立检测）。</div></div>
        <span class="sw on" data-act="noop"><i></i></span></div>
    </div>
    <div class="group">
      <div class="gh">应用（${S.apps.length}）</div>
      ${S.apps.length ? S.apps.map(a => `
        <div class="grow"><div class="l">${h(a.name)}<div class="d">${h(a.bundleId || '无 bundle id')} · 今日记录 ${num(a.today)} 次</div></div>
          <span class="sw ${enabledMap[a.bundleId] === false ? '' : 'on'}" data-act="app" data-b="${h(a.bundleId)}"><i></i></span></div>`).join('')
      : `<div class="empty"><div class="t">还没有可控制的应用</div><div class="d">开启监视后，出现在日志里的应用会列在这里。</div></div>`}
    </div>`;
  $('#main').querySelectorAll('[data-act]').forEach(el => el.addEventListener('click', async () => {
    const a = el.dataset.act;
    if (a === 'fullscreen') {
      const v = !S.cfg.pauseInFullscreen; await bridge.call('config.set', { pauseInFullscreen: v });
      S.cfg.pauseInFullscreen = v; renderApps();
    }
    if (a === 'app') {
      const b = el.dataset.b; const map = Object.assign({}, S.cfg.appEnabled || {});
      map[b] = map[b] === false ? true : false;
      await bridge.call('config.set', { appEnabled: map }); S.cfg.appEnabled = map; renderApps();
    }
  }));
}

/* ───────── 设置 ───────── */
function renderSettings() {
  const c = S.cfg || {};
  const modes = [['off', '关闭'], ['shadow', '观察'], ['auto', '自动关闭']];
  const ths = [['conservative', '保守 0.92'], ['balanced', '平衡 0.85'], ['aggressive', '激进 0.75']];
  $('#main').innerHTML = `
    <div class="ph"><h1>设置</h1><span class="sub">全部本地保存 · 不上传任何内容</span></div>
    <div class="group"><div class="gh">运行模式</div>
      <div class="grow"><div class="l">当前模式<div class="d">观察 = 只记录不动作；自动 = 超过阈值就关。</div></div>
        <div class="radio">${modes.map(([k, t]) => `<span class="${(c.mode || 'shadow') === k ? 'on' : ''}" data-act="mode" data-k="${k}">${t}</span>`).join('')}</div></div>
      <div class="grow"><div class="l">判定阈值<div class="d">越高越保守（只会关把握更大的）。</div></div>
        <div class="radio">${ths.map(([k, t]) => `<span class="${(c.threshold || 'balanced') === k ? 'on' : ''}" data-act="th" data-k="${k}">${t}</span>`).join('')}</div></div>
    </div>
    <div class="group"><div class="gh">浏览器网页</div>
      <div class="grow"><div class="l">用桌面规则处理浏览器网页</div>
        <div class="radio">${[['auto', '自动'], ['extension', '仅网页扩展'], ['desktop', '桌面规则']].map(([k, name]) =>
          `<button type="button" class="btn ${(c.browserWebFallback == null ? k === 'auto' : c.browserWebFallback === (k === 'desktop') && k !== 'auto') ? 'pri' : 'gho'}" data-act="browserWebFallback" data-k="${k}">${name}</button>`).join('')}</div></div>
    </div>
    <div class="group"><div class="gh">分类开关</div>
      ${S.boot.categories.map(({ id: k, on: defaultOn }) => {
        const on = (c.categories || {})[k] ?? defaultOn;
        return `<div class="grow"><div class="l">${catZh(k)}${k === 'cookieConsent' ? '<div class="d">合规敏感：自动关闭同意横幅在部分法域有风险，默认关闭。</div>' : ''}</div>
          <span class="sw ${on ? 'on' : ''}" data-act="cat" data-k="${k}"><i></i></span></div>`;
      }).join('')}
    </div>
    <div class="group"><div class="gh">隐私与数据</div>
      <div class="grow"><div class="l">数据目录<div class="d mono" style="font-size:10px">${h(S.boot.dataDir || '')}</div></div>
        <button class="btn gho" data-act="openData">打开</button></div>
      <div class="grow"><div class="l">清空全部本地数据<div class="d">规则、日志、配置全部删除，不可恢复。</div></div>
        <button class="btn" data-act="clear">清空</button></div>
    </div>
    <div class="group"><div class="gh">诊断</div>
      <div class="grow"><div class="l">辅助功能权限<div class="d" id="perm-diag">正在读取…</div></div>
        <span class="chip ${S.boot.trusted ? 'a' : 'w'}">${S.boot.trusted ? '已授权' : '未授权'}</span></div>
      <div class="grow"><div class="l">系统设置</div>
        <button class="btn" data-act="permission">打开辅助功能设置</button></div>
      <div class="grow"><div class="l">窗口监视</div><span class="chip ${S.boot.watching ? 'a' : 'w'}">${S.boot.watching ? '运行中' : '未启动'}</span></div>
      <div class="grow"><div class="l">版本</div><span class="dim num">${h(S.boot.version || '')}</span></div>
    </div>`;
  $('#main').querySelectorAll('[data-act]').forEach(el => el.addEventListener('click', async () => {
    const a = el.dataset.act;
    if (a === 'mode') { await bridge.call('config.set', { mode: el.dataset.k }); S.cfg.mode = el.dataset.k; renderChrome(); renderSettings(); toast('模式已更新'); }
    if (a === 'th') { await bridge.call('config.set', { threshold: el.dataset.k }); S.cfg.threshold = el.dataset.k; renderSettings(); }
    if (a === 'browserWebFallback') {
      const value = el.dataset.k === 'auto' ? null : el.dataset.k === 'desktop';
      await bridge.call('config.set', { browserWebFallback: value });
      S.cfg.browserWebFallback = value; renderSettings();
    }
    if (a === 'cat') {
      const k = el.dataset.k; const cats = Object.assign({}, S.cfg.categories || {});
      const nowOn = cats[k] ?? S.boot.categories.find(item => item.id === k)?.on; cats[k] = !nowOn;
      await bridge.call('config.set', { categories: cats }); S.cfg.categories = cats; renderSettings();
    }
    if (a === 'openData') bridge.call('open.dataDir');
    if (a === 'permission') await bridge.call('open.permission');
    if (a === 'clear') { await bridge.call('clear.data'); S.boot = await bootstrap2(); S.cfg = S.boot.config; S.rules = []; S.logs = []; toast('已清空本地数据'); renderSettings(); renderChrome(); }
  }));
  loadPermDiag();
}

async function loadPermDiag() {
  const el = document.getElementById('perm-diag');
  if (!el) return;
  const d = await bridge.call('permission.diag');
  if (!el.isConnected || typeof d?.axTrusted !== 'boolean') return;
  const copies = d.runningCopies || [];
  el.innerHTML = `系统授权：${d.axTrusted ? '已授权' : '未授权'} · 窗口读取：${d.windowRead ? '成功' : '未确认'}${Number.isInteger(d.axError) ? '（AX ' + d.axError + '）' : ''}<br>
    PID：${h(d.pid)} · CDHash：<span class="mono">${h((d.cdhash || '').slice(0,16))}</span><br>
    路径：<span class="mono">${h(d.path)}</span>` +
    (copies.length ? `<br>其他运行副本：${copies.map(h).join('、')}` : '') +
    (d.launchedFromVolume ? `<br>当前运行位置：磁盘映像` : '');
}

/* ───────── 一键探测（浮层） ───────── */
function showProbe(res) {
  S.probe = res;
  const items = res.items || [];
  const selectable = items.filter(i => !i.locked);
  const preselect = selectable.filter(i => i.verdict === 'auto').map(i => i.id);
  const ov = $('#ov-probe');
  ov.classList.remove('hidden');
  ov.innerHTML = `<div class="panel">
    <div class="tb">${ic('radar', 15).replace('class="i"', 'class="i" style="color:#35B08A"')}
      <span class="t">探测结果</span><span class="c">当前屏幕</span>
      <span class="r"><span class="num">${items.length}</span> 个候选 · ${res.tookMs}ms
        <span class="link" data-act="close">${ic('x', 13)}</span></span></div>
    <div class="body">
      ${items.length ? items.map((it, i) => `
        <div class="prow ${it.locked ? 'locked' : ''}" data-id="${it.id}">
          <span class="cb ${it.locked ? 'dis' : (preselect.includes(it.id) ? 'on' : '')}">${preselect.includes(it.id) ? ic('check', 10) : ''}</span>
          <span class="idx num">${i + 1}</span>
          <div class="thumb"><i></i><i></i><i></i></div>
          <div class="meta"><div class="nm" ${it.locked ? 'style="color:#B7BFCC"' : ''}>${h(it.title)}</div>
            <div class="sb" ${it.locked ? 'style="color:#7A8494"' : ''}>
              ${it.locked ? h(it.lockReason) : `<span class="conf"><i style="width:${Math.round(it.score * 100)}%"></i></span>
              <span class="num">${it.score.toFixed(2)}</span>· ${h(it.categoryZh)} · ${h(it.appName)}`}</div></div>
          <span class="chip ${it.locked ? 'l' : it.verdict === 'auto' ? 'a' : 'w'}">${it.locked ? '锁定' : it.verdict === 'auto' ? '自动关闭' : it.verdict === 'suggest' ? '建议' : '忽略'}</span>
        </div>`).join('') : `<div class="empty"><div class="t">没扫到可操作的窗口</div><div class="d">当前屏幕没有可处理的候选窗口。</div></div>`}
    </div>
    <div class="ft">
      <button class="btn gho" data-act="selall">全选建议关闭 (${preselect.length})</button>
      <button class="btn" data-act="close-now">立即关闭</button>
      <button class="btn pri" data-act="add-rule">加入名单</button>
    </div></div>`;
  const state = new Set(preselect);
  const rows = ov.querySelectorAll('.prow[data-id]');
  rows.forEach(r => {
    if (r.classList.contains('locked')) return;
    r.addEventListener('click', () => {
      const id = r.dataset.id;
      const cb = r.querySelector('.cb');
      if (state.has(id)) { state.delete(id); cb.classList.remove('on'); cb.innerHTML = ''; }
      else { state.add(id); cb.classList.add('on'); cb.innerHTML = ic('check', 10); }
    });
  });
  ov.querySelectorAll('[data-act]').forEach(el => el.addEventListener('click', async (e) => {
    e.stopPropagation();
    const a = el.dataset.act;
    if (a === 'close') closeProbe();
    if (a === 'selall') { items.filter(i => !i.locked).forEach(i => state.add(i.id)); showProbe(res); }
    if (a === 'close-now' || a === 'add-rule') {
      const ids = [...state];
      if (!ids.length) { toast('先勾选要处理的弹窗'); return; }
      const r = await bridge.call('probe.act', { ids, action: a === 'close-now' ? 'close' : 'addRule' });
      closeProbe();
      toast(a === 'close-now' ? `已关闭 ${num(r.closed)} 个${r.failed ? '（' + r.failed + ' 个关不掉）' : ''}` : `已加入名单 ${num(r.rules)} 条`);
      await route(S.page === 'overview' ? 'overview' : S.page);
    }
  }));
  ov.addEventListener('click', (e) => { if (e.target === ov) closeProbe(); });
}
function closeProbe() { const ov = $('#ov-probe'); ov.classList.add('hidden'); ov.innerHTML = ''; S.probe = null; }

/* ───────── 截取登记（浮层） ───────── */
function showCapture(p) {
  if (S.capture?.id !== p.id) S.capStrict = 'text';
  S.capture = p;
  const ov = $('#ov-capture');
  ov.classList.remove('hidden');
  const locked = p.locked;
  ov.innerHTML = `<div class="panel cap">
    <div class="tb">${ic('cam', 15).replace('class="i"', 'class="i" style="color:#35B08A"')}
      <span class="t">登记这个弹窗</span><span class="c">${h(p.windowTitle || p.appName)}</span>
      <span class="r"><span class="link" data-act="close">${ic('x', 13)}</span></span></div>
    <div class="inner">
      <div class="top">
        <div class="shot">区域<br>${Math.round(p.w)}×${Math.round(p.h)}</div>
        <div class="kv">
          识别到：<b>${h((p.text || '（未读到文字）').slice(0, 46))}</b><br>
          应用：<b>${h(p.appName)}</b> · 分类：<b>${h(p.categoryZh)}</b><br>
          位置：<b>${h(anchorZh(p.anchor))}</b>
        </div>
      </div>
      ${locked ? `<div class="warnrow" style="margin-top:12px">${ic('lock', 14)}
        <div>${h(p.lockReason || '这是系统/安全类确认框')}。本程序不会自动关闭它。</div></div>
      <div class="ft" style="margin:12px -16px -14px"><button class="btn gho" data-act="close" style="flex:1">知道了</button></div>`
      : `<div style="margin-top:14px;border-top:1px solid var(--line);padding-top:10px">
          <div style="font-size:11px;color:var(--text3);margin-bottom:6px">怎么认它？</div>
          <div class="opt ${S.capStrict === 'text' ? 'on' : ''}" data-act="strict" data-k="text"><span class="dot"></span>
            <div><div class="o1">文案一样才关</div><div class="o2">推荐 · 最稳，误伤最少</div></div></div>
          <div class="opt ${S.capStrict === 'visual' ? 'on' : ''}" data-act="strict" data-k="visual"><span class="dot"></span>
            <div><div class="o1">文案和尺寸匹配</div><div class="o2">允许尺寸小幅变化</div></div></div>
          <div class="opt ${S.capStrict === 'anchor' ? 'on' : ''}" data-act="strict" data-k="anchor"><span class="dot"></span>
            <div><div class="o1">限定相同位置和尺寸</div><div class="o2">按文案、尺寸和屏幕位置匹配</div></div></div>
        </div>
        <div class="ft" style="margin:12px -16px -14px">
          <button class="btn gho" data-act="test">试关一下</button>
          <button class="btn" data-act="once">只关这一次</button>
          <button class="btn pri" data-act="register">加入名单</button>
        </div>`}
    </div></div>`;
  ov.querySelectorAll('[data-act]').forEach(el => el.addEventListener('click', async (e) => {
    e.stopPropagation();
    const a = el.dataset.act;
    if (a === 'close') closeCapture();
    if (a === 'strict') { S.capStrict = el.dataset.k; showCapture(p); }
    if (a === 'test' || a === 'once') {
      const r = await bridge.call('capture.test');
      toast(r && r.ok ? `已关闭（${r.detail}）` : `关不掉：${(r && r.detail) || '没找到关闭控件'}`);
      if (r && r.ok) {
        if (a === 'once') closeCapture();
        else ov.querySelectorAll('[data-act="test"],[data-act="once"]').forEach(button => { button.disabled = true; });
      }
      await route(S.page);
    }
    if (a === 'register') {
      const r = await bridge.call('capture.register', { strict: S.capStrict });
      if (!r?.ok) { toast(r?.detail || '登记失败'); return; }
      closeCapture();
      toast(`已加入名单：${r.title}`);
      await route('rules');
    }
  }));
  ov.addEventListener('click', (e) => { if (e.target === ov) closeCapture(); });
}
function closeCapture() { const ov = $('#ov-capture'); ov.classList.add('hidden'); ov.innerHTML = ''; S.capture = null; }
function anchorZh(a) {
  return ({ left: '左边缘', right: '右边缘', top: '顶部', bottom: '底部', corner_br: '右下角', corner_bl: '左下角', corner_tr: '右上角', corner_tl: '左上角', center: '居中', none: '未识别' })[a] || a || '未识别';
}

/* ───────── 事件 / toast ───────── */
async function onEvent(name, payload) {
  if (name === 'candidate') {
    if (S.page === 'overview') { await refreshStats(); renderOverview(); }
    const acted = payload.acted && payload.actionResult;
    if (acted) toast(`已关闭「${(payload.window && payload.window.title) || '弹窗'}」`);
  }
  if (name === 'probe') showProbe(payload);
  if (name === 'capture') showCapture(payload);
  if (name === 'navigate') route(payload.page || 'overview');
  if (name === 'state') { S.boot = await bootstrap2(); S.cfg = S.boot.config; renderChrome(); if (S.page === 'overview') renderOverview(); }
  if (name === 'toast') toast(payload.text);
  if (name === 'perm') applyPermission(payload);
}

function applyPermission(status) {
  if (typeof status?.trusted !== 'boolean') return;
  S.boot.trusted = status.trusted;
  if (typeof status.watching === 'boolean') S.boot.watching = status.watching;
  renderChrome();
  if (S.page === 'settings') renderSettings();
}

let toastTimer = null;
function toast(text) {
  const t = $('#toast');
  t.classList.remove('hidden');
  t.innerHTML = `${ic('check', 14).replace('class="i"', 'class="i" style="color:#35B08A"')}<span>${h(text)}</span>`;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => t.classList.add('hidden'), 2600);
}
