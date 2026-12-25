// Parse formulas before Markdown escapes/emphasis, while leaving code spans,
// fenced code and link destinations to the Markdown parser.
const markup = (() => {
  const md = markdownit({ html: false, breaks: true, linkify: true });
  const escape = md.utils.escapeHtml;
  md.validateLink = value => /^https?:\/\//i.test(value);
  md.renderer.rules.image = (tokens, i) => {
    const token = tokens[i];
    return `<a href="${escape(token.attrGet('src'))}">图片：${escape(token.content || '打开链接')}</a>`;
  };

  // Allow emphasis adjacent to Chinese punctuation without inserting any
  // invisible characters into selected text or code.
  const cjk = /[\p{Script=Han}\p{Script=Hiragana}\p{Script=Katakana}\p{Script=Hangul}]/u;
  md.inline.ruler.before('emphasis', 'cjk', state => {
    if (state.src[state.pos] !== '*' || Object.hasOwn(state, 'scanDelims')) return false;
    const scan = state.scanDelims;
    state.scanDelims = function (start, split) {
      const result = scan.call(this, start, split);
      if (this.src[start] === '*') {
        const left = this.src[start - 1] || ' ', right = this.src[start + result.length] || ' ';
        if (cjk.test(left) && !/\s/.test(right)) result.can_open = true;
        if (cjk.test(right) && !/\s/.test(left)) result.can_close = true;
      }
      return result;
    };
    return false;
  });

  const pairs = new Map([['\\(', '\\)'], ['\\[', '\\]'], ['$$', '$$'], ['$', '$']]);
  function endMarker(text, from, marker) {
    for (let i = from; i < text.length; i++) {
      if (text.startsWith(marker, i)) return i;
      if (marker === '$' && (text[i] === '\n' || text[i] === '`')) break;
      if (text[i] === '\\') i++;
    }
    return -1;
  }
  md.inline.ruler.before('escape', 'formula', (state, silent) => {
    const { src, pos, posMax } = state;
    if (src[pos] !== '$' && src[pos] !== '\\') return false;
    let open = src.slice(pos, pos + 2);
    if (!pairs.has(open)) open = src[pos];
    const close = pairs.get(open);
    if (!close) return false;
    const start = pos + open.length;
    if (open === '$' && (/[\da-z]/i.test(src[pos - 1] || '') || /\s/.test(src[start]))) return false;
    const end = endMarker(src, start, close);
    if (end < 0 && state.env.streaming && !src.slice(start, posMax).includes('\n') &&
        (open === '\\(' || open === '\\[' || open === '$$' || /^([a-z]|\\)[^$`]*$/i.test(src.slice(start, posMax)))) {
      if (!silent) state.push('pendingMath', '', 0);
      state.pos = posMax;
      return true;
    }
    if (end <= start || end + close.length > posMax) return false;
    const value = src.slice(start, end);
    if (open === '$' && (/\s$|^[\d.,\s]+$|^\d[\d.,]*\s+(and|to)\b|\]\(/i.test(value) || /\d/.test(src[end + 1]))) return false;
    if (!silent) {
      const token = state.push('formula', '', 0);
      token.content = value;
      token.block = open === '$$' || open === '\\[';
    }
    state.pos = end + close.length;
    return true;
  });

  // A display equation can interrupt a paragraph, span empty lines or live in a list.
  md.block.ruler.before('fence', 'displayFormula', (state, line, last, silent) => {
    if (state.sCount[line] - state.blkIndent >= 4) return false;
    const start = state.bMarks[line] + state.tShift[line];
    const open = state.src.slice(start, start + 2);
    if (open !== '$$' && open !== '\\[') return false;
    const close = pairs.get(open);
    let cursor = line;
    for (; cursor < last; cursor++) {
      const part = state.src.slice(state.bMarks[cursor] + state.tShift[cursor] + (cursor === line ? 2 : 0), state.eMarks[cursor]);
      if (/^(```|~~~)/.test(part)) return false;
      const end = endMarker(part, 0, close);
      if (end === -1) continue;
      if (part.slice(end + 2).trim()) return false;
      if (silent) return true;
      const token = state.push('formula', '', 0);
      token.content = state.getLines(line, cursor + 1, state.blkIndent, false).trim().slice(2, -2);
      token.block = true;
      token.map = [line, cursor + 1];
      state.line = cursor + 1;
      return true;
    }
    if (state.env.streaming && last === state.lineMax) {
      if (silent) return true;
      const token = state.push('pendingMath', '', 0);
      token.map = [line, last];
      state.line = last;
      return true;
    }
    return false;
  }, { alt: ['paragraph', 'blockquote', 'list'] });

  function formula(text, displayMode) {
    try {
      return katex.renderToString(text.trim(), { displayMode, trust: false, strict: 'ignore', maxSize: 16, maxExpand: 1000 });
    } catch {
      return `<code class="formula-error" title="无法排版，显示公式原文">${escape(text)}</code>`;
    }
  }
  md.renderer.rules.formula = (tokens, i) => formula(tokens[i].content, tokens[i].block);
  md.renderer.rules.pendingMath = () => '<span class="pending-math" aria-label="公式生成中">⋯</span>';
  md.renderer.rules.table_open = () => '<div class="table-scroll"><table>';
  md.renderer.rules.table_close = () => '</table></div>';
  md.renderer.rules.code_block = md.renderer.rules.fence = (tokens, i, options, env) => {
    const token = tokens[i];
    const language = token.info.trim().split(/\s/)[0].toLowerCase();
    const code = token.content.replace(/\n$/, '');
    if (language === 'math') return formula(code, true);
    const id = env.snippets.push({ language, code }) - 1;
    return `<section class="snippet" data-index="${id}"></section>`;
  };

  // Reuse complete blocks during a stream, including their selections, expanded
  // diagrams and scroll positions. Reference definitions can change earlier links.
  function render(target, text, streaming) {
    try {
      const env = { snippets: [], streaming };
      const tokens = md.parse(text, env);
      const lines = text.split(/\r\n?|\n/);
      const references = JSON.stringify(env.references);
      let index = 0;
      for (let i = 0; i < tokens.length;) {
        const start = i, first = tokens[i++];
        if (first.nesting === 1) while (i < tokens.length && tokens[i++].level !== 0) {}
        const source = first.map && lines.slice(...first.map).join('\n');
        const old = target.children[index++];
        const key = `${first.type}:${references}:${source}`;
        if (old && old.blockKey === key && source && !(old.pending && !streaming)) continue;
        const block = document.createElement('div');
        block.blockKey = key;
        block.className = `block ${first.type}`;
        block.innerHTML = md.renderer.render(tokens.slice(start, i), md.options, env);
        block.pending = !!block.querySelector('.pending-math');
        if (old) old.replaceWith(block); else target.append(block);
        for (const snippet of block.querySelectorAll('.snippet')) {
          const data = env.snippets[snippet.dataset.index];
          block.pending = streaming;
          snippetView(snippet, data, streaming);
        }
      }
      while (target.children.length > index) target.lastElementChild.remove();
    } catch (error) {
      console.warn('Message formatting failed', error.name);
      const fallback = document.createElement('div');
      fallback.className = 'plain';
      fallback.textContent = text;
      target.replaceChildren(fallback);
    }
  }
  return { render };
})();
