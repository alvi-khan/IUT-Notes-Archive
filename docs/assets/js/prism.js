/**
 * Prism.js Syntax Highlighting Engine & Language Grammars
 * Optimized for IUT Lecture Notes Archive
 * Supports: Java, C#, C, C++, Python, SQL, Bash
 * Includes Line Numbers Plugin
 */

(function () {
  const Prism = {
    languages: {},
    plugins: {},

    Token: class Token {
      constructor(type, content, alias) {
        this.type = type;
        this.content = content;
        this.alias = alias;
      }

      static stringify(o, language) {
        if (typeof o === 'string') {
          return o.replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;');
        }
        if (Array.isArray(o)) {
          return o.map(e => Token.stringify(e, language)).join('');
        }
        const classes = ['token', o.type];
        if (o.alias) {
          if (Array.isArray(o.alias)) classes.push(...o.alias);
          else classes.push(o.alias);
        }
        return `<span class="${classes.join(' ')}">${Token.stringify(o.content, language)}</span>`;
      }
    },

    tokenize(text, grammar) {
      let tokens = [text];
      for (const token in grammar) {
        if (!Object.prototype.hasOwnProperty.call(grammar, token) || !grammar[token]) continue;
        let patterns = grammar[token];
        patterns = Array.isArray(patterns) ? patterns : [patterns];

        for (let j = 0; j < patterns.length; ++j) {
          let patternObj = patterns[j];
          let inside = patternObj.inside;
          let lookbehind = !!patternObj.lookbehind;
          let alias = patternObj.alias;
          let pattern = patternObj.pattern || patternObj;

          let newTokens = [];
          for (let i = 0; i < tokens.length; i++) {
            let str = tokens[i];
            if (str instanceof Prism.Token) {
              newTokens.push(str);
              continue;
            }

            let flags = (pattern.flags || '').replace('g', '') + 'g';
            let regex = new RegExp(pattern.source, flags);
            let lastIndex = 0;
            let match;

            while ((match = regex.exec(str)) !== null) {
              let matchIndex = match.index;
              let matchStr = match[0];

              if (lookbehind && match[1]) {
                const lb = match[1].length;
                matchIndex += lb;
                matchStr = matchStr.slice(lb);
              }

              if (matchIndex > lastIndex) {
                newTokens.push(str.slice(lastIndex, matchIndex));
              }

              const content = inside ? Prism.tokenize(matchStr, inside) : matchStr;
              newTokens.push(new Prism.Token(token, content, alias));
              lastIndex = matchIndex + matchStr.length;

              if (regex.lastIndex === match.index) {
                regex.lastIndex++;
              }
            }

            if (lastIndex < str.length) {
              newTokens.push(str.slice(lastIndex));
            }
          }
          tokens = newTokens;
        }
      }
      return tokens;
    },

    highlight(text, grammar, language) {
      const tokens = Prism.tokenize(text, grammar);
      return Prism.Token.stringify(tokens, language);
    },

    highlightElement(element) {
      const language = (element.className.match(/\blanguage-([\w-]+)\b/i) || [, ''])[1].toLowerCase();
      const grammar = Prism.languages[language] || Prism.languages.clike;
      if (!grammar) return;

      // Replacing textContent with tokens would erase Word's hyperlink targets.
      if (!element.querySelector('a.doc-link')) {
        element.innerHTML = Prism.highlight(element.textContent, grammar, language);
      }

      // Line numbers plugin execution
      const pre = element.parentElement;
      if (pre && pre.classList.contains('line-numbers')) {
        Prism.plugins.lineNumbers.apply(pre, element);
      }
    },

    highlightAll() {
      document.querySelectorAll('code[class*="language-"]').forEach(el => {
        Prism.highlightElement(el);
      });
    }
  };

  // Clike Grammar
  Prism.languages.clike = {
    comment: [
      { pattern: /(^|[^\\])\/\*[\s\S]*?(?:\*\/|$)/, lookbehind: true },
      { pattern: /(^|[^\\:])\/\/.*/, lookbehind: true }
    ],
    string: {
      pattern: /(["'])(?:\\(?:\r\n|[\s\S])|(?!\1)[^\\\r\n])*\1/
    },
    'class-name': {
      pattern: /(\b(?:class|interface|extends|implements|instanceof|new)\s+|\b(?:public|private|protected)\s+(?:static\s+)?)(?!void|int|double|float|boolean|char|byte|short|long|var)[A-Z]\w*/,
      lookbehind: true
    },
    keyword: /\b(?:abstract|assert|boolean|break|byte|case|catch|char|class|const|continue|default|do|double|else|enum|extends|final|finally|float|for|goto|if|implements|import|instanceof|int|interface|long|native|new|null|package|private|protected|public|return|short|static|strictfp|super|switch|synchronized|this|throw|throws|transient|try|void|volatile|while|var)\b/,
    boolean: /\b(?:true|false)\b/,
    function: /\b[a-zA-Z_]\w*(?=\s*\()/,
    number: /\b0x[\da-f]+\b|(?:\b\d+(?:\.\d*)?|\B\.\d+)(?:e[+-]?\d+)?/i,
    operator: /[<>]=?|[!=]=?=?|--?|\+\+?|&&?|\|\|?|[?*/~^%+-]=?/,
    punctuation: /[{}[\];(),.:]/
  };

  // C# Grammar
  Prism.languages.csharp = Object.assign({}, Prism.languages.clike, {
    keyword: /\b(?:abstract|as|async|await|base|bool|break|byte|case|catch|char|checked|class|const|continue|decimal|default|delegate|do|double|else|enum|event|explicit|extern|false|finally|fixed|float|for|foreach|goto|if|implicit|in|int|interface|internal|is|lock|long|namespace|new|null|object|operator|out|override|params|private|protected|public|readonly|ref|return|sbyte|sealed|short|sizeof|stackalloc|static|string|struct|switch|this|throw|true|try|typeof|uint|ulong|unchecked|unsafe|ushort|using|virtual|void|volatile|while|yield|var|get|set|value)\b/,
    generic: {
      pattern: /<[A-Za-z0-9_,\s<>]+>(?=\s*[\(\{\;])/,
      alias: 'class-name'
    }
  });
  Prism.languages.cs = Prism.languages.csharp;

  // Java Grammar
  Prism.languages.java = Object.assign({}, Prism.languages.clike, {
    annotation: {
      pattern: /(^|[^.])@\w+(?:\([^)]*\))?/,
      lookbehind: true,
      alias: 'punctuation'
    },
    keyword: /\b(?:abstract|assert|boolean|break|byte|case|catch|char|class|const|continue|default|do|double|else|enum|extends|final|finally|float|for|goto|if|implements|import|instanceof|int|interface|long|native|new|null|package|private|protected|public|return|short|static|strictfp|super|switch|synchronized|this|throw|throws|transient|try|void|volatile|while|var|yield|record|sealed|permits)\b/
  });

  // C Grammar
  Prism.languages.c = Object.assign({}, Prism.languages.clike, {
    macro: {
      pattern: /(^\s*)#\s*[a-zA-Z_]\w*(?:[ \t]+[^\r\n]*)?/m,
      lookbehind: true,
      alias: 'keyword'
    },
    keyword: /\b(?:auto|break|case|char|const|continue|default|do|double|else|enum|extern|float|for|goto|if|inline|int|long|register|restrict|return|short|signed|sizeof|static|struct|switch|typedef|union|unsigned|void|volatile|while|_Bool|_Complex|_Imaginary)\b/
  });

  // C++ Grammar
  Prism.languages.cpp = Object.assign({}, Prism.languages.c, {
    keyword: /\b(?:alignas|alignof|and|and_eq|asm|auto|bitand|bitor|bool|break|case|catch|char|char16_t|char32_t|class|compl|const|constexpr|const_cast|continue|decltype|default|delete|do|double|dynamic_cast|else|enum|explicit|export|extern|false|float|for|friend|goto|if|inline|int|long|mutable|namespace|new|noexcept|not|not_eq|nullptr|operator|or|or_eq|private|protected|public|register|reinterpret_cast|return|short|signed|sizeof|static|static_assert|static_cast|struct|switch|template|this|thread_local|throw|true|try|typedef|typeid|typename|union|unsigned|using|virtual|void|volatile|wchar_t|while|xor|xor_eq)\b/
  });

  // Python Grammar
  Prism.languages.python = {
    comment: {
      pattern: /(^|[^\\])#.*/,
      lookbehind: true
    },
    string: {
      pattern: /(?:"""[\s\S]*?"""|'''[\s\S]*?'''|(["'])(?:\\(?:\r\n|[\s\S])|(?!\1)[^\\\r\n])*\1)/
    },
    decorator: {
      pattern: /@\w+(?:\.\w+)*/,
      alias: 'punctuation'
    },
    keyword: /\b(?:and|as|assert|async|await|break|class|continue|def|del|elif|else|except|finally|for|from|global|if|import|in|is|lambda|nonlocal|not|or|pass|raise|return|try|while|with|yield)\b/,
    boolean: /\b(?:True|False|None)\b/,
    function: /\b[a-zA-Z_]\w*(?=\s*\()/,
    number: /\b0x[\da-f]+\b|(?:\b\d+(?:\.\d*)?|\B\.\d+)(?:e[+-]?\d+)?/i,
    operator: /[-+*\/%=!<>&|^~:]+/,
    punctuation: /[{}[\];(),.]/
  };
  Prism.languages.py = Prism.languages.python;

  // SQL Grammar
  Prism.languages.sql = {
    comment: [
      { pattern: /(^|[^\\])\/\*[\s\S]*?(?:\*\/|$)/, lookbehind: true },
      { pattern: /(^|[^\\:])--.*/, lookbehind: true }
    ],
    string: {
      pattern: /(["'])(?:\\(?:\r\n|[\s\S])|(?!\1)[^\\\r\n])*\1/
    },
    keyword: /\b(?:SELECT|FROM|WHERE|INSERT|INTO|VALUES|UPDATE|SET|DELETE|JOIN|INNER|LEFT|RIGHT|FULL|OUTER|CROSS|ON|GROUP|BY|HAVING|ORDER|ASC|DESC|LIMIT|OFFSET|UNION|ALL|DISTINCT|AS|AND|OR|NOT|IN|BETWEEN|LIKE|IS|NULL|CREATE|TABLE|ALTER|DROP|INDEX|VIEW|PRIMARY|KEY|FOREIGN|REFERENCES|CHECK|DEFAULT|CONSTRAINT|TRIGGER|PROCEDURE|FUNCTION|DATABASE|USE|SHOW|DESCRIBE|EXPLAIN)\b/i,
    boolean: /\b(?:TRUE|FALSE)\b/i,
    number: /\b\d+(?:\.\d+)?\b/,
    operator: /[=<>!]+|[-+*\/%]/,
    punctuation: /[;(),.]/
  };

  // Bash / Shell Grammar
  Prism.languages.bash = {
    comment: {
      pattern: /(^|[^\\])#.*/,
      lookbehind: true
    },
    string: {
      pattern: /(["'])(?:\\(?:\r\n|[\s\S])|(?!\1)[^\\\r\n])*\1/
    },
    variable: /\$[a-zA-Z_]\w*|\$\{[^}]+\}/,
    keyword: /\b(?:if|then|else|elif|fi|for|while|in|do|done|case|esac|function|select|time)\b/,
    builtin: /\b(?:cd|echo|export|exit|pwd|read|source|alias|chmod|chown|cp|mkdir|mv|rm|grep|sed|awk|curl|git|deno|python|node|npm)\b/,
    operator: /&&|\|\||>>|>|<|\||&/,
    punctuation: /[{}[\];(),]/
  };
  Prism.languages.sh = Prism.languages.bash;

  // Line Numbers Plugin
  Prism.plugins.lineNumbers = {
    apply(pre, codeElement) {
      // Remove any existing line-numbers-rows
      const existing = pre.querySelector('.line-numbers-rows');
      if (existing) existing.remove();

      const text = (codeElement.textContent || '').replace(/\r\n/g, '\n').replace(/\r/g, '\n');
      const match = text.match(/\n(?!$)/g);
      let lineCount = match ? match.length + 1 : 1;

      const rows = document.createElement('span');
      rows.className = 'line-numbers-rows';
      rows.setAttribute('aria-hidden', 'true');
      for (let i = 0; i < lineCount; i++) {
        rows.appendChild(document.createElement('span'));
      }
      pre.appendChild(rows);
    }
  };

  // Auto-run on DOM ready
  if (document.readyState === 'loading') {
    document.addEventListener('DOMContentLoaded', Prism.highlightAll);
  } else {
    Prism.highlightAll();
  }

  window.Prism = Prism;
})();
