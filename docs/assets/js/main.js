/**
 * IUT Notes Archive - Interactive Enhancements
 * - Real-time Sidebar and Note Filter
 * - Image Lightbox Modal
 * - Scrollspy Table of Contents
 * - Copy Code Snippet
 * - Mobile Navigation Drawer
 */

// Set to true to enable the donation buttons and bKash support modal.
const DONATIONS_ENABLED = false;

document.addEventListener('DOMContentLoaded', () => {
  // Clean up any legacy theme settings (dark mode only)
  try {
    localStorage.removeItem('iut_notes_theme');
    document.documentElement.removeAttribute('data-theme');
  } catch (e) {}

  initSidebarToggle();
  initSearch();
  initLightbox();
  initScrollspy();
  initCodeCopy();
  initSupportModal();
});

// Shared focus/background handling for navigation, image, and support overlays.
function createOverlayController(root, { onOpen, onClose, keepInteractive = [] }) {
  let opened = false;
  let returnFocus = null;
  let background = [];
  root.setAttribute('tabindex', '-1');
  root.setAttribute('aria-hidden', 'true');
  root.inert = true;
  function focusable() {
    return [...root.querySelectorAll('a[href], button:not([disabled]), input:not([disabled]), [tabindex]:not([tabindex="-1"])')]
      .filter(element => element.getClientRects().length && !element.closest('[inert]'));
  }
  function lockBackground() {
    const allowed = [root, ...keepInteractive];
    background = [];
    function visit(parent) {
      for (const element of parent.children) {
        if (allowed.includes(element)) continue;
        if (allowed.some(target => element.contains(target))) visit(element);
        else {
          background.push([element, element.inert]);
          element.inert = true;
        }
      }
    }
    visit(document.body);
  }
  const controller = {
    isOpen: () => opened,
    open(trigger = document.activeElement) {
      if (opened) return;
      returnFocus = trigger;
      opened = true;
      root.inert = false;
      root.setAttribute('aria-hidden', 'false');
      onOpen();
      lockBackground();
      (focusable()[0] || root).focus();
    },
    close(restoreFocus = true) {
      if (!opened) return;
      opened = false;
      onClose();
      for (const [element, wasInert] of background) element.inert = wasInert;
      background = [];
      if (restoreFocus && returnFocus?.isConnected && !returnFocus.closest('[inert]')) returnFocus.focus();
      root.inert = true;
      root.setAttribute('aria-hidden', 'true');
    }
  };
  document.addEventListener('keydown', event => {
    if (!opened) return;
    if (event.key === 'Escape') {
      event.preventDefault();
      controller.close();
    } else if (event.key === 'Tab') {
      const items = focusable();
      const first = items[0] || root;
      const last = items[items.length - 1] || root;
      if (!items.length || !root.contains(document.activeElement)) {
        event.preventDefault();
        first.focus();
      } else if (event.shiftKey && document.activeElement === first) {
        event.preventDefault();
        last.focus();
      } else if (!event.shiftKey && document.activeElement === last) {
        event.preventDefault();
        first.focus();
      }
    }
  });
  return controller;
}

// 1. Mobile Sidebar Toggle with Backdrop
function initSidebarToggle() {
  const toggleBtn = document.getElementById('sidebar-toggle');
  const sidebar = document.getElementById('app-sidebar');
  if (!toggleBtn || !sidebar) return;
  const backdrop = document.createElement('div');
  backdrop.className = 'sidebar-backdrop';
  document.body.appendChild(backdrop);
  const drawer = createOverlayController(sidebar, {
    keepInteractive: [backdrop, toggleBtn],
    onOpen() {
      sidebar.classList.add('open');
      backdrop.classList.add('open');
      document.body.classList.add('sidebar-open');
      sidebar.setAttribute('role', 'dialog');
      sidebar.setAttribute('aria-modal', 'true');
      sidebar.setAttribute('aria-label', 'Course navigation');
      toggleBtn.setAttribute('aria-expanded', 'true');
      toggleBtn.setAttribute('aria-label', 'Close course navigation');
    },
    onClose() {
      sidebar.classList.remove('open');
      backdrop.classList.remove('open');
      document.body.classList.remove('sidebar-open');
      sidebar.removeAttribute('role');
      sidebar.removeAttribute('aria-modal');
      toggleBtn.setAttribute('aria-expanded', 'false');
      toggleBtn.setAttribute('aria-label', 'Open course navigation');
    }
  });
  toggleBtn.setAttribute('aria-controls', sidebar.id);
  toggleBtn.setAttribute('aria-expanded', 'false');
  toggleBtn.setAttribute('aria-label', 'Open course navigation');
  toggleBtn.addEventListener('click', () => {
    if (window.innerWidth <= 900) {
      if (drawer.isOpen()) drawer.close();
      else drawer.open(toggleBtn);
    }
  });
  backdrop.addEventListener('click', () => drawer.close());
  sidebar.addEventListener('click', event => {
    if (event.target.closest('a') && window.innerWidth <= 900) drawer.close();
  });
  function syncViewport() {
    if (window.innerWidth > 900) {
      drawer.close(false);
      sidebar.inert = false;
      sidebar.removeAttribute('aria-hidden');
    } else if (!drawer.isOpen()) {
      const focusedInside = sidebar.contains(document.activeElement);
      if (focusedInside) toggleBtn.focus();
      sidebar.inert = true;
      sidebar.setAttribute('aria-hidden', 'true');
    }
  }
  syncViewport();
  window.addEventListener('resize', syncViewport);
}


// 2. Global Full-Text Search across Course Sections
function initSearch() {
  const searchInput = document.getElementById('search-input');
  if (!searchInput) return;

  const container = searchInput.closest('.search-container') || searchInput.parentElement;
  let panel = document.getElementById('search-results-panel');
  if (!panel) {
    panel = document.createElement('div');
    panel.id = 'search-results-panel';
    panel.className = 'search-results-panel';
    panel.style.display = 'none';
    container.appendChild(panel);
  }

  searchInput.setAttribute('role', 'combobox');
  searchInput.setAttribute('aria-autocomplete', 'list');
  searchInput.setAttribute('aria-controls', panel.id);
  searchInput.setAttribute('aria-expanded', 'false');
  panel.setAttribute('role', 'listbox');
  panel.setAttribute('aria-label', 'Matching note sections');
  const status = document.createElement('div');
  status.className = 'search-status';
  status.setAttribute('role', 'status');
  status.setAttribute('aria-atomic', 'true');
  container.appendChild(status);

  function escapeHtml(str) {
    if (!str) return '';
    return str
      .replace(/&/g, '&amp;')
      .replace(/</g, '&lt;')
      .replace(/>/g, '&gt;')
      .replace(/"/g, '&quot;')
      .replace(/'/g, '&#039;');
  }

  function highlightTerms(rawText, terms) {
    if (!rawText) return '';
    const validTerms = terms.map(t => t.trim()).filter(Boolean);
    if (!validTerms.length) return escapeHtml(rawText);

    // Build regex to match any term safely
    const escapedTerms = validTerms
      .sort((a, b) => b.length - a.length)
      .map(t => t.replace(/[.*+?^${}()|[\]\\]/g, '\\$&'));
    const regex = new RegExp(`(${escapedTerms.join('|')})`, 'gi');

    const parts = rawText.split(regex);
    return parts.map(part => {
      if (!part) return '';
      const lower = part.toLowerCase();
      const isMatch = validTerms.some(t => t.toLowerCase() === lower);
      return isMatch ? `<mark>${escapeHtml(part)}</mark>` : escapeHtml(part);
    }).join('');
  }

  function getSnippet(text, terms) {
    if (!text) return '';
    const lower = text.toLowerCase();
    let firstIdx = -1;
    let matchedLen = 0;
    for (const term of terms) {
      const idx = lower.indexOf(term);
      if (idx !== -1 && (firstIdx === -1 || idx < firstIdx)) {
        firstIdx = idx;
        matchedLen = term.length;
      }
    }
    if (firstIdx === -1) {
      const raw = text.length > 130 ? text.slice(0, 130) + '...' : text;
      return highlightTerms(raw, terms);
    }
    const start = Math.max(0, firstIdx - 45);
    const end = Math.min(text.length, firstIdx + matchedLen + 95);
    let snippet = text.slice(start, end);
    if (start > 0) snippet = '...' + snippet;
    if (end < text.length) snippet = snippet + '...';
    return highlightTerms(snippet, terms);
  }

  let selectedIndex = 0;

  function closePanel() {
    panel.style.display = 'none';
    searchInput.setAttribute('aria-expanded', 'false');
    searchInput.removeAttribute('aria-activedescendant');
    status.textContent = '';
    selectedIndex = 0;
  }

  function renderResults(q) {
    const rawQ = q.trim();
    if (!rawQ) {
      closePanel();
      return;
    }

    const terms = rawQ.toLowerCase().split(/\s+/).filter(Boolean);
    const data = Array.isArray(window.COURSE_SEARCH_DATA) ? window.COURSE_SEARCH_DATA : [];

    if (!data.length) {
      closePanel();
      status.textContent = 'Search data is unavailable.';
      return;
    }

    const matches = [];
    const fullQuery = rawQ.toLowerCase();

    for (const item of data) {
      const hLower = (item.h || '').toLowerCase();
      const tLower = (item.t || '').toLowerCase();
      const cLower = (item.c || '').toLowerCase();
      const nLower = (item.n || '').toLowerCase();
      const courseLower = (item.course || '').toLowerCase();

      // Course codes are searchable metadata, including when combined with a topic.
      let allMatch = true;
      for (const t of terms) {
        if (!hLower.includes(t) && !tLower.includes(t) && !cLower.includes(t) && !nLower.includes(t) && !courseLower.includes(t)) {
          allMatch = false;
          break;
        }
      }

      if (!allMatch) continue;

      let score = 0;
      if (hLower === fullQuery) score += 40;
      else if (hLower.includes(fullQuery)) score += 20;

      if (tLower.includes(fullQuery)) score += 15;

      for (const t of terms) {
        if (hLower.includes(t)) score += 8;
        if (tLower.includes(t)) score += 5;
        if (cLower.includes(t)) score += 2;
        if (courseLower.includes(t)) score += 5;
      }

      matches.push({ item, score });
    }

    matches.sort((a, b) => b.score - a.score);
    // This is the site's search interface, not just an autocomplete preview.
    // Keep every match reachable through scrolling and the existing arrow keys.
    const results = matches;

    if (results.length === 0) {
      panel.innerHTML = `<div class="search-empty">No results found for "<strong>${escapeHtml(rawQ)}</strong>"</div>`;
      panel.style.display = 'block';
      searchInput.setAttribute('aria-expanded', 'true');
      searchInput.removeAttribute('aria-activedescendant');
      status.textContent = 'No matching note sections.';
      selectedIndex = -1;
      return;
    }

    selectedIndex = 0;
    // Each record owns its course path. The page supplies its relative site root,
    // which also works under GitHub Pages project prefixes and local file URLs.
    const prefix = document.body.dataset.siteRoot;
    let html = `
      <div class="search-results-header">
        <span>Found ${matches.length} section${matches.length === 1 ? '' : 's'}</span>
        <span class="search-key-hint">&uarr;&darr; navigate &bull; &crarr; open &bull; esc</span>
      </div>
      <div class="search-results-list">
    `;

    results.forEach((m, idx) => {
      const url = escapeHtml(`${prefix}${m.item.p}${m.item.s || ''}`);
      const headingHl = highlightTerms(m.item.h, terms);
      const noteHl = escapeHtml(m.item.t);
      const snippetHl = getSnippet(m.item.c, terms);

      html += `
        <a href="${url}" id="search-option-${idx}" role="option" aria-selected="${idx === 0}" tabindex="-1" class="search-result-item ${idx === 0 ? 'selected' : ''}" data-index="${idx}">
          <div class="search-item-top">
            <span class="search-item-heading">${headingHl}</span>
            <span class="search-item-badge">${escapeHtml(m.item.course)} · Note ${escapeHtml(m.item.n)}</span>
          </div>
          <div class="search-item-note">${noteHl}</div>
          ${snippetHl ? `<div class="search-item-snippet">${snippetHl}</div>` : ''}
        </a>
      `;
    });

    html += `</div>`;
    panel.innerHTML = html;
    panel.style.display = 'block';
    searchInput.setAttribute('aria-expanded', 'true');
    searchInput.setAttribute('aria-activedescendant', 'search-option-0');
    status.textContent = `${matches.length} matching section${matches.length === 1 ? '' : 's'}. Showing all results. Use the arrow keys to select a result and Enter to open it.`;
  }

  searchInput.addEventListener('input', (e) => {
    renderResults(e.target.value);
  });

  searchInput.addEventListener('focus', (e) => {
    if (e.target.value.trim()) {
      renderResults(e.target.value);
    }
  });

  searchInput.addEventListener('keydown', (e) => {
    const items = panel.querySelectorAll('.search-result-item');
    if (e.key === 'Tab') {
      closePanel();
      return;
    }
    if (!items.length || panel.style.display === 'none') {
      if (e.key === 'Escape') {
        closePanel();
        searchInput.blur();
      }
      return;
    }

    if (e.key === 'ArrowDown') {
      e.preventDefault();
      selectedIndex = (selectedIndex + 1) % items.length;
      updateSelected(items);
    } else if (e.key === 'ArrowUp') {
      e.preventDefault();
      selectedIndex = (selectedIndex - 1 + items.length) % items.length;
      updateSelected(items);
    } else if (e.key === 'Enter') {
      e.preventDefault();
      if (selectedIndex >= 0 && selectedIndex < items.length) {
        const item = items[selectedIndex];
        const targetUrl = item.getAttribute('href');
        closePanel();
        if (targetUrl) {
          window.location.href = targetUrl;
        }
      }
    } else if (e.key === 'Escape') {
      closePanel();
      searchInput.blur();
    }
  });

  // Close panel on item click
  panel.addEventListener('click', (e) => {
    if (e.target.closest('.search-result-item')) {
      closePanel();
    }
  });

  function updateSelected(items) {
    items.forEach((item, idx) => {
      item.setAttribute('aria-selected', String(idx === selectedIndex));
      if (idx === selectedIndex) {
        item.classList.add('selected');
        searchInput.setAttribute('aria-activedescendant', item.id);
        item.scrollIntoView({ block: 'nearest' });
      } else {
        item.classList.remove('selected');
      }
    });
  }

  // Close panel when clicking outside
  document.addEventListener('click', (e) => {
    if (!container.contains(e.target)) {
      closePanel();
    }
  });

  // Global keyboard shortcut: "/" or "Ctrl+K" focuses search
  document.addEventListener('keydown', (e) => {
    const activeEl = document.activeElement;
    const isInput = activeEl && (['INPUT', 'TEXTAREA', 'SELECT'].includes(activeEl.tagName) || activeEl.isContentEditable);
    const isSearchFocusKey = (e.key === '/' && !isInput) ||
                             ((e.ctrlKey || e.metaKey) && e.key.toLowerCase() === 'k');
    if (isSearchFocusKey) {
      e.preventDefault();
      searchInput.focus();
      searchInput.select();
    }
  });
}

// 3. Image Lightbox Modal
function initLightbox() {
  let modal = document.getElementById('lightbox-modal');
  if (!modal) {
    modal = document.createElement('div');
    modal.id = 'lightbox-modal';
    modal.className = 'lightbox-modal';
    modal.innerHTML = `
      <button class="lightbox-close" aria-label="Close image">&times;</button>
      <img class="lightbox-content" src="" alt="Enlarged view">
    `;
    document.body.appendChild(modal);
  }
  
  const modalImg = modal.querySelector('.lightbox-content');
  const closeBtn = modal.querySelector('.lightbox-close');
  modal.setAttribute('role', 'dialog');
  modal.setAttribute('aria-modal', 'true');
  modal.setAttribute('aria-label', 'Enlarged diagram');
  // All overlays share the drawer's focus trap/background restoration. Merely
  // displaying a div leaves keyboard focus behind the visible dialog.
  const controller = createOverlayController(modal, {
    onOpen() {
      modal.classList.add('active');
      document.body.classList.add('modal-open');
    },
    onClose() {
      modal.classList.remove('active');
      document.body.classList.remove('modal-open');
    }
  });
  
  document.querySelectorAll('.note-img').forEach(img => {
    img.setAttribute('tabindex', '0');
    img.setAttribute('role', 'button');
    img.setAttribute('aria-haspopup', 'dialog');
    img.setAttribute('aria-controls', modal.id);
    const openImage = () => {
      modalImg.src = img.src;
      modalImg.alt = img.alt;
      controller.open(img);
    };
    img.addEventListener('click', openImage);
    img.addEventListener('keydown', event => {
      if (event.key === 'Enter' || event.key === ' ') {
        event.preventDefault();
        openImage();
      }
    });
  });
  
  const closeModal = () => controller.close();
  if (closeBtn) closeBtn.addEventListener('click', closeModal);
  modal.addEventListener('click', (e) => {
    if (e.target === modal) closeModal();
  });
}

// 4. Scrollspy for Table of Contents
function initScrollspy() {
  const headings = Array.from(document.querySelectorAll('.note-heading[id]'));
  const tocLinks = Array.from(document.querySelectorAll('.toc-box a, .toc-item a'));
  if (headings.length === 0 || tocLinks.length === 0) return;
  
  function setActive(id) {
    tocLinks.forEach(link => {
      const match = link.getAttribute('href') === `#${id}`;
      link.classList.toggle('active', match);
      if (match) {
        link.style.color = 'var(--accent-cyan)';
        link.style.fontWeight = '700';
      } else {
        link.style.color = '';
        link.style.fontWeight = '';
      }
    });
  }

  const visibleHeadings = new Set();
  const observer = new IntersectionObserver((entries) => {
    entries.forEach(entry => {
      if (entry.isIntersecting) {
        visibleHeadings.add(entry.target);
      } else {
        visibleHeadings.delete(entry.target);
      }
    });

    if (visibleHeadings.size > 0) {
      const firstVisible = headings.find(h => visibleHeadings.has(h));
      if (firstVisible) {
        setActive(firstVisible.getAttribute('id'));
      }
    }
  }, {
    rootMargin: '-80px 0px -70% 0px'
  });
  
  headings.forEach(h => observer.observe(h));
}

// 5. Copy Code Functionality
function initCodeCopy() {
  document.querySelectorAll('.btn-copy').forEach(btn => {
    const container = btn.closest('.code-container') || btn.closest('.code-block');
    if (!container) return;
    const status = document.createElement('span');
    status.className = 'search-status';
    status.setAttribute('role', 'status');
    status.setAttribute('aria-atomic', 'true');
    container.appendChild(status);
    btn.addEventListener('click', async (e) => {
      e.preventDefault();
      const code = container.querySelector('code');
      if (!code) return;

      const text = code.innerText || code.textContent || '';
      const textSpan = btn.querySelector('.copy-text') || btn;
      if (!btn.dataset.originalText) {
        btn.dataset.originalText = textSpan.textContent;
      }
      const originalText = btn.dataset.originalText;

      let copied = false;
      try {
        if (navigator.clipboard?.writeText) {
          await navigator.clipboard.writeText(text);
          copied = true;
        }
      } catch {
        // A denied or unavailable Clipboard API still permits a legacy attempt.
      }
      if (!copied) copied = fallbackCopy(text);
      btn.classList.toggle('copied', copied);
      textSpan.textContent = copied ? 'Copied!' : 'Copy failed';
      status.textContent = copied ? 'Code copied.' : 'Copy failed. Select the code and copy it manually.';
      if (btn._copyTimeout) clearTimeout(btn._copyTimeout);
      btn._copyTimeout = setTimeout(() => {
        textSpan.textContent = originalText;
        btn.classList.remove('copied');
        btn._copyTimeout = null;
      }, 2000);
    });
  });
}

function fallbackCopy(text) {
  const previousFocus = document.activeElement;
  const ta = document.createElement('textarea');
  ta.value = text;
  ta.style.position = 'fixed';
  ta.style.top = '-9999px';
  ta.style.left = '-9999px';
  ta.style.opacity = '0';
  document.body.appendChild(ta);
  try {
    ta.focus({ preventScroll: true });
    ta.select();
    return document.execCommand('copy');
  } catch {
    return false;
  } finally {
    // Removing the focused textarea sends keyboard users back to BODY unless
    // the original control is restored, on both success and failure paths.
    ta.remove();
    if (previousFocus?.isConnected && !previousFocus.closest('[inert]')) previousFocus.focus({ preventScroll: true });
  }
}

// 6. bKash Support Modal ("Buy Me Tea")
function initSupportModal(enabled = DONATIONS_ENABLED) {
  if (!enabled) return;

  const triggerBtns = document.querySelectorAll('#support-btn, .btn-tea-support');
  if (!triggerBtns.length) return;

  document.documentElement.classList.add('donations-enabled');

  let modal = document.getElementById('support-modal');
  if (!modal) {
    const assetsPrefix = `${document.body.dataset.siteRoot}assets/`;
    modal = document.createElement('div');
    modal.id = 'support-modal';
    modal.className = 'support-modal-backdrop';
    modal.innerHTML = `
      <div class="support-modal-dialog" role="dialog" aria-labelledby="support-modal-title" aria-modal="true">
        <button class="support-modal-close" id="support-modal-close" aria-label="Close dialog">&times;</button>
        <div class="support-modal-body">
          <div class="support-tea-header-icon">&#9749;</div>
          <h2 class="support-title" id="support-modal-title">Buy Me Tea</h2>
          <p class="support-desc">
            If these notes and diagrams helped your studies, consider buying me tea via bKash!
          </p>
          
          <div class="support-modal-grid">
            <div class="support-grid-left">
              <div class="support-qr-card">
                <div class="support-qr-wrapper">
                  <img src="${assetsPrefix}img/bkash-qr.png" alt="bKash QR Code" class="support-qr-img" id="bkash-qr-image">
                </div>
                <div class="support-qr-caption">Scan via bKash App</div>
              </div>
            </div>

            <div class="support-grid-right">
              <div class="support-contributor-box">
                <div class="contributor-box-title">Contributor Recognition</div>
                <p class="contributor-box-text">
                  Include your <strong>Name, Batch &amp; Dept</strong> in the reference field (e.g. <code>Tasmir CSE'21</code>) to get added to the contributor list on the site!
                </p>
              </div>

              <div class="support-steps">
                <div class="support-step">
                  <span class="step-num">1.</span>
                  <span>Open bKash App &bull; Tap <strong>Scan QR</strong></span>
                </div>
                <div class="support-step">
                  <span class="step-num">2.</span>
                  <span>Enter any amount you'd like to chip in</span>
                </div>
                <div class="support-step">
                  <span class="step-num">3.</span>
                  <span>Reference: <code>Name Batch Dept</code></span>
                </div>
              </div>
            </div>
          </div>
        </div>
      </div>
    `;
    document.body.appendChild(modal);
  }

  // Setup QR image fallback if image file is not found
  function showQrPlaceholder() {
    const wrapper = modal.querySelector('.support-qr-wrapper');
    if (wrapper && !wrapper.querySelector('.support-qr-placeholder')) {
      wrapper.innerHTML = `
        <div class="support-qr-placeholder">
          <div class="qr-placeholder-icon">&#9749;</div>
          <div class="qr-placeholder-text">bKash QR Code</div>
          <div class="qr-placeholder-sub">Place your QR image at <code>docs/assets/img/bkash-qr.png</code></div>
        </div>
      `;
    }
  }

  const qrImg = modal.querySelector('#bkash-qr-image');
  if (qrImg) {
    qrImg.addEventListener('error', showQrPlaceholder);
    if (qrImg.complete && qrImg.naturalWidth === 0) {
      showQrPlaceholder();
    }
  }

  // Setup Close Handlers
  const controller = createOverlayController(modal, {
    onOpen() {
      modal.classList.add('active');
      document.body.classList.add('modal-open');
    },
    onClose() {
      modal.classList.remove('active');
      document.body.classList.remove('modal-open');
    }
  });
  const closeBtn = modal.querySelector('#support-modal-close');
  const closeModal = () => controller.close();

  if (closeBtn) closeBtn.addEventListener('click', closeModal);
  modal.addEventListener('click', (e) => {
    if (e.target === modal) closeModal();
  });
  triggerBtns.forEach(btn => {
    btn.addEventListener('click', (e) => {
      e.preventDefault();
      controller.open(btn);
    });
  });
}

