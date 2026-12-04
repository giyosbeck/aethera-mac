import Foundation

/// The agent's eyes and hands in Aethera's own browser: the page's visible clickable/typable elements, numbered, plus
/// a slice of its text — and clicks/typing on those numbers. JavaScript only, no screenshots. Password fields are
/// listed as such and never typed into.
@MainActor
enum AgentPage {
    struct Element: Decodable, Equatable, Sendable {
        let n: Int
        let kind: String
        let label: String
        let secret: Bool
    }

    struct Snapshot: Decodable, Equatable, Sendable {
        let title: String
        let url: String
        let els: [Element]
        let text: String
    }

    static let maxElements = 40
    static let maxText = 900

    static let observeJS = """
    (() => {
      const sel = 'a[href],button,input:not([type=hidden]),textarea,select,[role=button],[role=link],[role=tab],[role=menuitem],[role=option],[role=searchbox],[contenteditable=true],summary';
      const out = []; let n = 0;
      document.querySelectorAll('[data-aethera]').forEach(e => e.removeAttribute('data-aethera'));
      for (const e of document.querySelectorAll(sel)) {
        const r = e.getBoundingClientRect(); const st = getComputedStyle(e);
        if (r.width < 4 || r.height < 4 || r.bottom < 0 || r.top > innerHeight || st.visibility === 'hidden' || st.display === 'none') continue;
        const label = (e.getAttribute('aria-label') || e.innerText || e.value || e.placeholder || e.title || e.getAttribute('alt') || e.name || '').trim().replace(/\\s+/g, ' ').slice(0, 60);
        if (!label && e.tagName !== 'INPUT' && e.tagName !== 'TEXTAREA') continue;
        e.setAttribute('data-aethera', String(n));
        out.push({n: n, kind: e.tagName.toLowerCase() + (e.type ? ':' + e.type : ''), label: label, secret: e.type === 'password'});
        if (++n >= \(maxElements)) break;
      }
      // The text in view right now, main content first — the top of the page never changed as it scrolled (test).
      const root = document.querySelector('main, article, [role=main], #content, #main') || document.body;
      let text = '';
      if (root) {
        const w = document.createTreeWalker(root, NodeFilter.SHOW_TEXT);
        while (w.nextNode() && text.length < \(maxText)) {
          const t = w.currentNode.textContent.replace(/\\s+/g, ' ').trim(); if (t.length < 2) continue;
          const p = w.currentNode.parentElement; if (!p) continue;
          const r = p.getBoundingClientRect();
          if (r.bottom < 0 || r.top > innerHeight || r.width === 0) continue;
          text += t + ' ';
        }
      }
      text = text.slice(0, \(maxText));
      return JSON.stringify({title: document.title || '', url: location.href, els: out, text: text});
    })()
    """

    static func observe() async -> Snapshot? {
        guard AgentBrowser.shared.isOpen, let json = await AgentBrowser.shared.evaluate(observeJS),
              let data = json.data(using: .utf8) else { return nil }
        return try? JSONDecoder().decode(Snapshot.self, from: data)
    }

    /// What the model reads: "[3] button: Search" lines, password fields marked.
    nonisolated static func render(_ s: Snapshot?) -> String {
        guard let s, s.url.hasPrefix("http") else { return "PAGE: (no page open yet — use go)" }
        let lines = s.els.map { "[\($0.n)] \($0.kind)\($0.secret ? " (password — never type here)" : ""): \($0.label)" }
        return "PAGE: \(s.title) — \(s.url)\n" + lines.joined(separator: "\n") + "\nTEXT: \(s.text)"
    }

    static func click(_ n: Int) async -> String {
        await AgentBrowser.shared.evaluate("""
            (() => { const e = document.querySelector('[data-aethera="\(n)"]'); if (!e) return 'missing';
              e.scrollIntoView({block: 'center'}); e.click(); return 'ok'; })()
            """) ?? "missing"
    }

    /// Replaces the field's text (React-safe: the native value setter + input/change events); `submit` presses Enter.
    static func type(_ n: Int, _ text: String, submit: Bool) async -> String {
        let literal = jsString(text)
        return await AgentBrowser.shared.evaluate("""
            (() => { const e = document.querySelector('[data-aethera="\(n)"]'); if (!e) return 'missing';
              if (e.type === 'password') return 'password';
              e.focus();
              if (e.isContentEditable) { e.textContent = \(literal); } else {
                const proto = e.tagName === 'TEXTAREA' ? HTMLTextAreaElement.prototype : HTMLInputElement.prototype;
                const set = Object.getOwnPropertyDescriptor(proto, 'value').set; set.call(e, \(literal)); }
              e.dispatchEvent(new Event('input', {bubbles: true})); e.dispatchEvent(new Event('change', {bubbles: true}));
              if (\(submit)) {
                const k = {key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true};
                e.dispatchEvent(new KeyboardEvent('keydown', k)); e.dispatchEvent(new KeyboardEvent('keypress', k));
                e.dispatchEvent(new KeyboardEvent('keyup', k));
                if (e.form) { e.form.requestSubmit ? e.form.requestSubmit() : e.form.submit(); }
              }
              return 'ok'; })()
            """) ?? "missing"
    }

    /// Brings the first place the page mentions `words` into view (what a person does with ⌘F).
    static func find(_ words: String) async -> String {
        await AgentBrowser.shared.evaluate("""
            (() => { const q = \(jsString(words.lowercased())); if (!q) return 'nothing to find';
              const w = document.createTreeWalker(document.body, NodeFilter.SHOW_TEXT);
              while (w.nextNode()) { if (w.currentNode.textContent.toLowerCase().includes(q)) {
                  w.currentNode.parentElement.scrollIntoView({block: 'center'}); return 'found'; } }
              return 'not on this page'; })()
            """) ?? "not on this page"
    }

    /// Enter on a field that already holds the text (submits its search form).
    static func pressEnter(_ n: Int) async -> String {
        await AgentBrowser.shared.evaluate("""
            (() => { const e = document.querySelector('[data-aethera="\(n)"]'); if (!e) return 'missing';
              if (e.type === 'password') return 'password'; e.focus();
              const k = {key: 'Enter', code: 'Enter', keyCode: 13, which: 13, bubbles: true};
              e.dispatchEvent(new KeyboardEvent('keydown', k)); e.dispatchEvent(new KeyboardEvent('keypress', k));
              e.dispatchEvent(new KeyboardEvent('keyup', k));
              if (e.form) { e.form.requestSubmit ? e.form.requestSubmit() : e.form.submit(); }
              return 'pressed Enter'; })()
            """) ?? "missing"
    }

    static func scroll(_ direction: String) async {
        _ = await AgentBrowser.shared.evaluate("window.scrollBy(0, \(direction == "up" ? -1 : 1) * innerHeight * 0.8); 'ok'")
    }

    /// A Swift string as a JavaScript string literal (JSON encoding escapes quotes, backslashes, newlines).
    nonisolated static func jsString(_ s: String) -> String {
        let data = (try? JSONEncoder().encode(s)) ?? Data("\"\"".utf8)
        return String(decoding: data, as: UTF8.self)
    }
}
