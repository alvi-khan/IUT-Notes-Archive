# Shared page chrome. All callers escape dynamic breadcrumb labels before passing HTML.
function Get-SiteHead([string]$title, [string]$siteRoot) {
    return @"
  <meta charset="UTF-8">
  <meta name="viewport" content="width=device-width, initial-scale=1.0">
  <title>$(Escape-Html $title)</title>
  <link rel="preconnect" href="https://fonts.googleapis.com">
  <link rel="preconnect" href="https://fonts.gstatic.com" crossorigin>
  <link href="https://fonts.googleapis.com/css2?family=Google+Sans+Code:ital,wght@0,300..800;1,300..800&family=Jost:ital,wght@0,300..900;1,300..900&display=swap" rel="stylesheet">
  <link rel="stylesheet" href="${siteRoot}assets/css/style.css">
"@
}

function Get-SiteHeader([string]$siteRoot, [string]$breadcrumbsHtml, [switch]$withSidebar) {
    $sidebarButton = if ($withSidebar) { '      <button class="sidebar-toggle" id="sidebar-toggle" aria-label="Toggle navigation">&#9776;</button>' + "`n" } else { '' }
    return @"
  <!-- Header -->
  <header class="site-header">
    <div class="header-left">
${sidebarButton}      <a href="${siteRoot}index.html" class="site-logo">IUT Notes Archive</a>
      <nav class="breadcrumbs">$breadcrumbsHtml</nav>
    </div>
    <div class="header-right">
      <a href="https://github.com/alvi-khan/IUT-Notes-Archive" class="btn-support-icon" target="_blank" rel="noopener noreferrer" title="View on GitHub" aria-label="GitHub">
        <svg width="19" height="19" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path fill-rule="evenodd" clip-rule="evenodd" d="M12 2C6.477 2 2 6.484 2 12.017c0 4.425 2.865 8.18 6.839 9.504.5.092.682-.217.682-.483 0-.237-.008-.868-.013-1.703-2.782.605-3.369-1.343-3.369-1.343-.454-1.158-1.11-1.466-1.11-1.466-.908-.62.069-.608.069-.608 1.003.07 1.53 1.032 1.53 1.032.892 1.53 2.341 1.088 2.91.832.092-.647.35-1.088.636-1.338-2.22-.253-4.555-1.113-4.555-4.951 0-1.093.39-1.988 1.029-2.688-.103-.253-.446-1.272.098-2.65 0 0 .84-.27 2.75 1.026A9.564 9.564 0 0112 6.844c.85.004 1.705.115 2.504.337 1.909-1.296 2.747-1.027 2.747-1.027.546 1.379.202 2.398.1 2.651.64.7 1.028 1.595 1.028 2.688 0 3.848-2.339 4.695-4.566 4.943.359.309.678.92.678 1.855 0 1.338-.012 2.419-.012 2.747 0 .268.18.58.688.482A10.019 10.019 0 0022 12.017C22 6.484 17.522 2 12 2z"/></svg>
      </a>
      <button class="btn-support-icon" id="support-btn" type="button" title="Buy me tea" aria-label="Buy me tea">
        <span class="support-icon">&#9749;</span>
      </button>
      <div class="search-container">
        <input type="text" id="search-input" class="search-input" aria-label="Search course notes" placeholder="Search course... (/ to focus)" autocomplete="off">
        <div id="search-results-panel" class="search-results-panel" role="listbox" style="display: none;"></div>
      </div>
    </div>
  </header>
"@
}

function Get-SiteFooter() {
    return @"
      <!-- Footer -->
        <footer class="site-footer">
          <div class="site-footer-inner support-tea-section">
            <button class="btn-tea-support" type="button" aria-label="Buy me tea">
              <span class="tea-icon">&#9749;</span>
              <span>Buy me tea</span>
            </button>
            <div class="footer-github-links">
              <a href="https://github.com/alvi-khan/IUT-Notes-Archive" target="_blank" rel="noopener noreferrer" class="btn-github-bottom" aria-label="GitHub">
                <svg width="18" height="18" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path fill-rule="evenodd" clip-rule="evenodd" d="M12 2C6.477 2 2 6.484 2 12.017c0 4.425 2.865 8.18 6.839 9.504.5.092.682-.217.682-.483 0-.237-.008-.868-.013-1.703-2.782.605-3.369-1.343-3.369-1.343-.454-1.158-1.11-1.466-1.11-1.466-.908-.62.069-.608.069-.608 1.003.07 1.53 1.032 1.53 1.032.892 1.53 2.341 1.088 2.91.832.092-.647.35-1.088.636-1.338-2.22-.253-4.555-1.113-4.555-4.951 0-1.093.39-1.988 1.029-2.688-.103-.253-.446-1.272.098-2.65 0 0 .84-.27 2.75 1.026A9.564 9.564 0 0112 6.844c.85.004 1.705.115 2.504.337 1.909-1.296 2.747-1.027 2.747-1.027.546 1.379.202 2.398.1 2.651.64.7 1.028 1.595 1.028 2.688 0 3.848-2.339 4.695-4.566 4.943.359.309.678.92.678 1.855 0 1.338-.012 2.419-.012 2.747 0 .268.18.58.688.482A10.019 10.019 0 0022 12.017C22 6.484 17.522 2 12 2z"/></svg>
                <span>GitHub</span>
              </a>
              <a href="https://github.com/alvi-khan" target="_blank" rel="noopener noreferrer" class="footer-github-link">
                <svg width="15" height="15" viewBox="0 0 24 24" fill="currentColor" aria-hidden="true"><path fill-rule="evenodd" clip-rule="evenodd" d="M12 2C6.477 2 2 6.484 2 12.017c0 4.425 2.865 8.18 6.839 9.504.5.092.682-.217.682-.483 0-.237-.008-.868-.013-1.703-2.782.605-3.369-1.343-3.369-1.343-.454-1.158-1.11-1.466-1.11-1.466-.908-.62.069-.608.069-.608 1.003.07 1.53 1.032 1.53 1.032.892 1.53 2.341 1.088 2.91.832.092-.647.35-1.088.636-1.338-2.22-.253-4.555-1.113-4.555-4.951 0-1.093.39-1.988 1.029-2.688-.103-.253-.446-1.272.098-2.65 0 0 .84-.27 2.75 1.026A9.564 9.564 0 0112 6.844c.85.004 1.705.115 2.504.337 1.909-1.296 2.747-1.027 2.747-1.027.546 1.379.202 2.398.1 2.651.64.7 1.028 1.595 1.028 2.688 0 3.848-2.339 4.695-4.566 4.943.359.309.678.92.678 1.855 0 1.338-.012 2.419-.012 2.747 0 .268.18.58.688.482A10.019 10.019 0 0022 12.017C22 6.484 17.522 2 12 2z"/></svg>
                <span>alvi-khan</span>
              </a>
            </div>
          </div>
        </footer>
"@
}
