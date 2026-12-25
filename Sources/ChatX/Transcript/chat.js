'use strict';
const list = document.querySelector('#messages');
const earlier = document.querySelector('#earlier');
const follow = document.querySelector('#follow');
const main = document.querySelector('main');
const pageSize = 40;
let historyRows = [], firstVisible = 0, following = true, paused = false;

function el(tag, className, text) {
  const node = document.createElement(tag);
  if (className) node.className = className;
  if (text != null) node.textContent = text;
  return node;
}
function button(label, action, className) {
  const node = el('button', className, label);
  node.onclick = action;
  return node;
}
function send(node, action, extra = {}) {
  const id = node.closest('article').dataset.id;
  window.webkit.messageHandlers.transcript.postMessage({ id, action, ...extra });
}
function copyButton(code) {
  const control = button('复制', () => {
    send(control, 'copy', code === undefined ? {} : { code });
    control.textContent = '已复制';
    setTimeout(() => control.textContent = '复制', 1300);
  });
  return control;
}

let mermaidReady, diagramID = 0;
async function showDiagram(box, code, pre, bar) {
  if (!mermaidReady) mermaidReady = new Promise((resolve, reject) => {
    const script = el('script');
    script.src = 'vendor/mermaid.min.js';
    script.onerror = reject;
    script.onload = () => {
      mermaid.initialize({ startOnLoad: false, securityLevel: 'strict', suppressErrorRendering: true,
        theme: matchMedia('(prefers-color-scheme: dark)').matches ? 'dark' : 'default',
        flowchart: { htmlLabels: false }, maxEdges: 400 });
      resolve();
    };
    document.head.append(script);
  });
  try {
    await mermaidReady;
    if (!box.isConnected) return;
    const { svg } = await mermaid.render(`diagram${++diagramID}`, code);
    const image = el('img', 'diagram');
    image.alt = 'Mermaid 图表';
    image.src = 'data:image/svg+xml;charset=utf-8,' + encodeURIComponent(svg);
    await image.decode();
    if (!box.isConnected) return;
    pre.hidden = true;
    box.append(image);
    const toggle = button('源码', () => {
      image.hidden = !image.hidden;
      pre.hidden = !image.hidden;
      toggle.textContent = image.hidden ? '图表' : '源码';
    });
    bar.insertBefore(toggle, bar.children[1]);
  } catch { bar.firstChild.textContent = 'Mermaid · 无法绘制，显示源码'; }
}
function snippetView(container, { language, code }, streaming) {
  const bar = el('header');
  const box = el('div');
  const pre = el('pre');
  const content = el('code');
  if (code.length < 80000 && window.hljs?.getLanguage(language)) {
    content.innerHTML = hljs.highlight(code, { language, ignoreIllegals: true }).value;
  } else content.textContent = code;
  pre.append(content);
  box.append(pre);
  bar.append(el('span', '', language || '代码'));
  if (['html', 'svg'].includes(language)) bar.append(button('预览', () => send(bar, 'preview', { language, code })));
  const toggle = button('折叠', () => {
    box.hidden = !box.hidden;
    toggle.textContent = box.hidden ? '展开' : '折叠';
  });
  bar.append(copyButton(code), toggle);
  container.append(bar, box);
  if (language === 'mermaid' && !streaming && code.length < 50000) showDiagram(box, code, pre, bar);
}

function sourcesView(sources) {
  const section = el('details', 'sources');
  const seen = new Set();
  for (const { title, url } of sources) {
    if (seen.has(url) || !/^https?:\/\//i.test(url)) continue;
    let host;
    try { host = new URL(url).hostname; } catch { continue; }
    seen.add(url);
    const link = el('a');
    link.href = url;
    link.append(el('span', '', title || host), el('small', '', host));
    section.append(link);
  }
  if (!seen.size) return null;
  section.prepend(el('summary', '', `${seen.size} 个来源`));
  return section;
}

function searchesView(searches) {
  if (!searches?.length) return null;
  const section = el('details', 'search-activity');
  const active = searches.some(search => search.status === 'searching');
  const completed = searches.filter(search => search.status === 'completed').length;
  const summary = el('summary');
  summary.append(el('span', 'search-icon', '⌕'));
  summary.append(el('span', '', active ? `正在联网检索 · ${searches.length} 次` : `已联网检索 ${completed || searches.length} 次`));
  if (active) summary.append(el('span', 'thinking-dots', '···'));
  section.append(summary);
  for (const search of searches) {
    const item = el('div', 'search-call');
    const query = search.queries?.join(' · ') || (search.provider === 'exa' ? 'Exa 网页搜索' : '正在获取搜索词…');
    const label = el('div', 'search-query');
    label.append(el('span', 'search-status-dot' + (search.status === 'searching' ? ' active' : ''), ''));
    label.append(el('span', '', query));
    label.append(el('small', 'search-provider', search.provider === 'exa' ? 'Exa' : '内置搜索'));
    item.append(label);
    const urls = [...new Set(search.urls || [])];
    for (const url of urls) {
      if (!/^https?:\/\//i.test(url)) continue;
      let host;
      try { host = new URL(url).hostname; } catch { continue; }
      const link = el('a', 'search-result');
      link.href = url;
      link.append(el('span', '', host), el('small', '', url));
      item.append(link);
    }
    section.append(item);
  }
  return section;
}

function renderRow(row, data) {
  const user = data.role === 'user';
  if (!row) {
    row = el('article', data.role);
    row.dataset.id = data.id;
    row.setAttribute('aria-label', user ? '你' : 'ChatX');
    if (data.images.length || data.files.length) {
      const files = el('div', 'attachments');
      for (const src of data.images) {
        if (!/^data:image\/(png|jpeg|webp|gif);base64,/i.test(src)) continue;
        const imageBox = el('div', 'attachment-image');
        const image = el('img');
        image.src = src;
        image.alt = '图片附件';
        image.onclick = () => image.classList.toggle('large');
        const copyImage = button('复制图片', event => {
          event.stopPropagation();
          send(copyImage, 'copyImage', { src });
          copyImage.textContent = '已复制';
          setTimeout(() => copyImage.textContent = '复制图片', 1300);
        }, 'copy-image');
        imageBox.append(image, copyImage);
        files.append(imageBox);
      }
      for (const name of data.files) files.append(el('span', '', name));
      row.append(files);
    }
  row.searchActivity = el('div', 'search-activities');
  row.body = el('div', 'prose');
    row.reasoning = el('details', 'reasoning');
    row.reasoningSummary = el('summary');
    row.reasoningContent = el('div', 'reasoning-body');
    row.reasoning.append(row.reasoningSummary, row.reasoningContent);
    row.reasoning.open = !!data.streaming;
    row.reasoningWasStreaming = !!data.streaming;
    row.reasoningSuppressToggle = !!data.streaming;
    row.reasoning.addEventListener('toggle', () => {
      if (row.reasoningSuppressToggle) row.reasoningSuppressToggle = false;
      else row.reasoningOpen = row.reasoning.open;
    });
    row.footer = el('footer');
    row.append(row.reasoning, row.searchActivity, row.body, row.footer);
  }
  const body = row.body, footer = row.footer;
  const thought = data.reasoning || '';
  row.reasoning.hidden = !thought;
  if (thought) {
    if (data.streaming && !row.reasoningWasStreaming && !row.reasoning.open) {
      row.reasoningSuppressToggle = true;
      row.reasoning.open = true;
    }
    if (!data.streaming && row.reasoningWasStreaming && row.reasoningOpen === undefined && row.reasoning.open) {
      row.reasoningSuppressToggle = true;
      row.reasoning.open = false;
    }
    row.reasoningWasStreaming = !!data.streaming;
    row.reasoningSummary.replaceChildren(el('span', 'reasoning-title', data.streaming ? '思考中' : '思考过程'));
    if (data.streaming) row.reasoningSummary.append(el('span', 'thinking-dots', '···'));
    else if (!row.reasoning.open) row.reasoningSummary.append(el('span', 'reasoning-preview', thought.replace(/\s+/g, ' ').trim()));
    row.reasoningContent.replaceChildren();
    if (row.plain || typeof markup === 'undefined') row.reasoningContent.append(el('div', 'plain', thought));
    else markup.render(row.reasoningContent, thought, data.streaming);
  }
  const mode = button('原文', () => {
    row.plain = !row.plain;
    mode.textContent = row.plain ? '排版' : '原文';
    body.replaceChildren();
    renderBody();
  });
  function renderBody() {
    if (row.plain || typeof markup === 'undefined') body.replaceChildren(el('div', 'plain', data.text));
    else markup.render(body, data.text, data.streaming);
  }
  renderBody();
  const searchWasOpen = row.searchActivity.querySelector('.search-activity')?.open ?? false;
  row.searchActivity.replaceChildren();
  const searches = searchesView(data.searches);
  if (searches) { searches.open = searchWasOpen; row.searchActivity.append(searches); }
  footer.replaceChildren();
  row.querySelector('.sources')?.remove();
  if (data.streaming) {
    const status = el('span', 'status');
    status.dataset.started = data.created;
    status.dataset.label = data.text ? '正在生成' : data.reasoning ? '正在思考' : '正在等待回复';
    updateTime(status);
    footer.append(status);
  } else {
    const sources = sourcesView(data.sources);
    if (sources) footer.before(sources);
    if (user) {
      const expand = button('展开全文', () => {
        row.classList.toggle('expanded');
        expand.textContent = row.classList.contains('expanded') ? '收起' : '展开全文';
      }, 'expand');
      footer.append(expand);
    }
    if (data.text) footer.append(copyButton(), mode);
    else if (!data.searches?.some(search => search.status === 'searching')) footer.append(el('span', '', data.metrics ? (thought ? '思考已完成 · 未收到正文' : '未收到正文') : '已停止生成'));
    footer.append(button(user ? '编辑' : '重新生成', () => send(row, user ? 'edit' : 'retry'), 'mutate'));
    if (data.metrics) footer.append(el('span', 'metrics', data.metrics));
  }
  return row;
}
function updateTime(status) {
  const elapsed = Math.max(0, Math.floor((Date.now() - Number(status.dataset.started)) / 1000));
  status.textContent = `${status.dataset.label} · ${elapsed} 秒`;
}
setInterval(() => list.querySelectorAll('.status').forEach(updateTime), 1000);

const measure = new ResizeObserver(entries => {
  for (const { target } of entries) {
    const row = target.closest('article');
    if (row && !row.classList.contains('expanded')) row.classList.toggle('long', target.scrollHeight > target.clientHeight + 1);
  }
});
function discardLast() {
  const row = list.lastElementChild;
  measure.unobserve(row.body);
  row.remove();
}
function mount(index, before = null) {
  const row = renderRow(null, historyRows[index]);
  list.insertBefore(row, before);
  if (row.classList.contains('user')) measure.observe(row.body);
}
earlier.onclick = () => {
  const anchor = list.firstElementChild;
  const top = anchor.getBoundingClientRect().top;
  following = false;
  const start = Math.max(0, firstVisible - pageSize);
  for (let i = start; i < firstVisible; i++) mount(i, anchor);
  firstVisible = start;
  earlier.hidden = !firstVisible;
  scrollBy(0, anchor.getBoundingClientRect().top - top);
};

function atBottom() { return document.documentElement.scrollHeight - scrollY - innerHeight < 28; }
function updateFollowControl() {
  const streaming = historyRows.at(-1)?.streaming;
  follow.hidden = !streaming && atBottom();
  follow.textContent = following ? '暂停跟随' : streaming ? '↓ 跟随输出' : '↓ 回到底部';
}
function settle() {
  if (following && getSelection().isCollapsed) scrollTo(0, document.documentElement.scrollHeight);
  updateFollowControl();
}
follow.onclick = () => {
  paused = following && !!historyRows.at(-1)?.streaming;
  following = !paused;
  if (following) getSelection().removeAllRanges();
  settle();
};
addEventListener('scroll', () => {
  following = !paused && atBottom();
  updateFollowControl();
});
addEventListener('wheel', e => { if (e.deltaY < 0) following = false; }, { passive: true });
new ResizeObserver(settle).observe(main);

window.updateTranscript = (reset, start, rows, busy) => {
  document.body.classList.toggle('busy', busy);
  const added = start + rows.length > historyRows.length || rows.some(row => row.role === 'user');
  if (reset || start < firstVisible) {
    while (list.lastElementChild) discardLast();
    firstVisible = Math.max(0, start + rows.length - pageSize);
    following = true;
    paused = false;
  }
  if (added) { following = true; paused = false; }
  historyRows.length = start;
  for (const row of rows) historyRows.push(row);
  earlier.hidden = !firstVisible;
  const from = Math.max(0, start - firstVisible);
  if (list.children.length > from && rows[0]?.id === list.children[from].dataset.id) {
    renderRow(list.children[from], rows[0]);
    while (list.children.length > from + 1) discardLast();
  } else {
    while (list.children.length > from) discardLast();
  }
  for (let i = firstVisible + list.children.length; i < historyRows.length; i++) mount(i);
  settle();
};
