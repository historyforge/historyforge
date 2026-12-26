/* eslint no-console:0 */

import './js/add_child'
import './js/buildings'
import './js/census_form'
import './passkeys'

import '@hotwired/turbo-rails'
import './js/locality_picker'
import './js/record_navigation'

import './controllers'
import { loadMaps } from './loadMaps'
import { Notifier } from '@airbrake/browser'

const safariExtensionRejection = Symbol('Safari extension rejection')
const safariExtensionMessage = 'Invalid call to runtime.sendMessage(). Tab not found.'
const safariUserAgent = /\bVersion\/[\d.]+ (?:Mobile\/\w+ )?Safari\/[\d.]+$/

class BrowserErrorNotifier extends Notifier {
  notify(input) {
    const error = input?.error
    const message = typeof error === 'string' ? error : error?.message

    // Check the original rejection before Airbrake builds a reporting stack.
    if (input?.context?.unhandledRejection === true && message === safariExtensionMessage &&
        !error.stack && !error.fileName && !error.sourceURL && !error.noStack &&
        safariUserAgent.test(navigator.userAgent)) {
      return super.notify({
        ...input,
        context: { ...input.context, [safariExtensionRejection]: true }
      })
    }

    return super.notify(input)
  }
}

if (window.airbrakeCreds && window.env === 'production') {
  const applicationScript = document.currentScript?.src
  const airbrake = new BrowserErrorNotifier({
    projectId: window.airbrakeCreds.app_id,
    projectKey: window.airbrakeCreds.api_key,
    host: window.airbrakeCreds.host,
    environment: 'production'
  })

  airbrake.addFilter(notice => {
    if (notice.context[safariExtensionRejection]) return null

    const [{ backtrace, message }] = notice.errors
    const isMaskedExtensionFrame = frame => frame.file === 'webkit-masked-url://hidden/'

    // Safari hides extension script URLs in stacks exposed to the page.
    if (backtrace.length > 0 && backtrace.every(isMaskedExtensionFrame)) return null

    if (!applicationScript || !notice.context.unhandledRejection || message !== '[object Object]') return notice

    // For a stackless rejection, Airbrake captures its own two reporting frames
    // before Safari's dispatchEvent frame and the script that dispatched the event.
    const [notify, listener, dispatch, ...callers] = backtrace
    if (notify?.file === applicationScript && listener?.file === applicationScript &&
        dispatch?.file === '[native code]' && dispatch.function === 'dispatchEvent' &&
        callers.length > 0 && callers.every(isMaskedExtensionFrame)) {
      return null
    }

    return notice
  })
}

function initializeParallax() {
  document.querySelectorAll('[data-parallax][data-image-src]').forEach(element => {
    element.style.backgroundImage = `url(${JSON.stringify(element.dataset.imageSrc)})`
  })
}

// Ensure textareas and Trix editors maintain resize capability after Turbo navigation
// Turbo's page caching can interfere with native browser resize functionality
const initializeTextareaResize = () => {
  // Handle regular textareas
  const textareas = document.querySelectorAll('textarea');
  textareas.forEach((textarea) => {
    // Ensure resize CSS is applied (may be lost during Turbo navigation)
    if (!textarea.style.resize) {
      textarea.style.resize = 'both';
    }
    // Ensure overflow is set correctly for resize handles to appear
    if (!textarea.style.overflow || textarea.style.overflow === 'hidden') {
      textarea.style.overflow = 'auto';
    }
  });

  // Handle Trix rich text editors (only editable ones, not display versions)
  const trixEditors = document.querySelectorAll('trix-editor');
  trixEditors.forEach((editor) => {
    // Ensure resize CSS is applied to Trix editors
    if (!editor.style.resize) {
      editor.style.resize = 'both';
    }
    if (!editor.style.overflow || editor.style.overflow === 'hidden') {
      editor.style.overflow = 'auto';
    }
    // Ensure minimum height is maintained
    if (!editor.style.minHeight) {
      editor.style.minHeight = '200px';
    }
  });

  // Also handle .trix-content containers, but only when inside forms (editing mode)
  const trixContents = document.querySelectorAll('form .trix-content');
  trixContents.forEach((content) => {
    if (!content.style.resize) {
      content.style.resize = 'both';
    }
    if (!content.style.overflow || content.style.overflow === 'hidden') {
      content.style.overflow = 'auto';
    }
    if (!content.style.minHeight) {
      content.style.minHeight = '200px';
    }
  });
}

// Saved CMS templates can contain these inputs directly instead of using the Rails partials.
function initializeHomeSearch() {
  for (const kind of ['people', 'buildings']) {
    const input = document.getElementById(`search-${kind}-input`)
    if (!input) continue

    input.autocomplete = 'off'
    input.dataset.autocompleteUrl ||= `/search/${kind}`
    input.dataset.autocompleteKind ||= kind
    const controllers = (input.dataset.controller || '').split(/\s+/).filter(Boolean)
    if (!controllers.includes('autocomplete')) {
      input.dataset.controller = [...controllers, 'autocomplete'].join(' ')
    }
  }
}

// Initialize on both DOMContentLoaded (initial page load) and turbo:load (Turbo navigation)
const initializePage = () => {
  initializeHomeSearch()
  initializeParallax();
  initializeTextareaResize();
}

const initializeMaps = () => {
  const forge = document.getElementById('forge')
  const miniForge = document.getElementById('miniforge')
  if (!forge && !miniForge) return

  // Crawlers can follow MiniForge's server-rendered nearby links without loading the map.
  const crawler = /(?:bot|crawler|spider)\b/i.test(navigator.userAgent)
  if (!forge && crawler) return

  loadMaps().then(({ initializeForge, initializeMiniForge }) => {
    initializeForge()
    if (!crawler) initializeMiniForge()
  }).catch(error => console.error('Could not initialize maps', error))
}

document.addEventListener('DOMContentLoaded', initializePage)
document.addEventListener('turbo:load', initializePage)
document.addEventListener('DOMContentLoaded', initializeMaps)
document.addEventListener('turbo:load', initializeMaps)

// The header is data-turbo-permanent, so it can show a logged-in menu after the session
// expires. Compare the server-rendered auth state on each page to the header and reload
// when they disagree.
function syncAuthStateWithHeader() {
  if (!document.querySelector('#main-header')) return
  const authMeta = document.querySelector('meta[name="hf-auth"]')
  if (!authMeta) return

  const serverSignedIn = authMeta.content === 'signed-in'
  const headerShowsSignedIn = document.querySelector('#main-header #user-menu-item') !== null

  if (serverSignedIn !== headerShowsSignedIn) {
    window.location.reload()
  }
}

document.addEventListener('turbo:load', syncAuthStateWithHeader)

// Update header data (flag counts, login status) - called after login/logout or flag updates
// Update header from incoming Turbo response to avoid flashing
// Since header is permanent (data-turbo-permanent), Turbo won't replace it automatically
// We extract the new header HTML and update only #navbar-nav (the menu list) to preserve everything else
document.addEventListener('turbo:before-render', (event) => {
  try {
    const newDocument = event.detail.newBody;
    if (!newDocument) {
      return
    }

    const newHeader = newDocument.querySelector('#main-header');
    const currentHeader = document.querySelector('#main-header');

    if (newHeader && currentHeader) {
      // Update only the <ul> inside #navbar-nav (the menu list)
      // This preserves the logo, toggle button, and collapse wrapper
      const newNavbarNav = newHeader.querySelector('#navbar-nav');
      const currentNavbarNav = currentHeader.querySelector('#navbar-nav');

      if (newNavbarNav && currentNavbarNav) {
        // Get the ul element inside #navbar-nav
        const newNavList = newNavbarNav.querySelector('ul.navbar-nav');
        const currentNavList = currentNavbarNav.querySelector('ul.navbar-nav');

        if (newNavList && currentNavList) {
          const newNavHTML = newNavList.innerHTML;
          const currentNavHTML = currentNavList.innerHTML;

          // Only update if menu content actually changed
          if (newNavHTML !== currentNavHTML) {
            // Temporarily disable transitions to prevent flash
            currentNavList.style.transition = 'none';

            // Replace only the menu list items (preserves logo, toggle button, collapse wrapper, etc.)
            currentNavList.querySelectorAll('[data-bs-toggle=dropdown]').forEach(element => {
              window.bootstrap.Dropdown.getInstance(element)?.dispose();
            });
            currentNavList.innerHTML = newNavHTML;

            // Re-enable transitions after a brief delay
            setTimeout(() => {
              currentNavList.style.transition = '';
            }, 0);
          }
        }
      }
    }
  } catch (e) {
    // Don't let header update errors prevent page rendering
    console.error('Error updating header in turbo:before-render:', e);
  }
});

// Flag form submissions redirect, so header updates happen automatically via turbo:before-render
// No need for separate AJAX update

// Dynamically load cms.js if user gains CMS permissions after login
// Turbo merges <head> but may not execute new script tags
let cmsScriptLoaded = false;

document.addEventListener('turbo:load', () => {
  const cmsScriptTag = document.head.querySelector('script[src*="cms"]');

  // If cms.js script tag exists but we haven't loaded it yet
  if (cmsScriptTag && !cmsScriptLoaded && !window.initializeCMS) {
    cmsScriptLoaded = true;
    // Script tag exists but hasn't executed - load it manually
    const script = document.createElement('script');
    script.src = cmsScriptTag.src;
    script.type = 'text/javascript';
    script.onload = () => {
      // Trigger CMS initialization if it exists
      if (typeof window.initializeCMS === 'function') {
        window.initializeCMS();
      }
    };
    document.head.appendChild(script);
  } else if (!cmsScriptTag) {
    // Script tag removed (user logged out) - reset flag
    cmsScriptLoaded = false;
  }
});

window.showSubmitButton = function (id, token) {
  const input = document.getElementById(id)
  if (!input) return

  input.value = token
  input.form.querySelector('#contact-submit-btn').style.display = 'block'
}

document.addEventListener('click', event => {
  event.target.closest('.alert .closer')?.closest('.alert').remove()

  const map = event.target.closest('#search-map')
  if (!map) return
  event.preventDefault()
  const form = map.form
  const params = new URLSearchParams(new FormData(form))
  params.delete('reset')
  params.delete('results')
  if (map.dataset.localityId && !params.has('s[locality_id_in][]')) {
    params.append('s[locality_id_in][]', map.dataset.localityId)
  }
  params.set(map.dataset.year ? 'people' : 'buildings', map.dataset.year || '1')
  if (map.dataset.censusId) params.set('census', map.dataset.censusId)
  if (map.dataset.year) params.set('census_return', window.location.pathname + window.location.search)
  window.Turbo.visit('/forge?' + params)
})

const buildingAddressFields = ['house_number', 'street_prefix', 'street_name', 'street_suffix']
let buildingNamed = false
document.addEventListener('turbo:load', () => {
  buildingNamed = !!document.getElementById('building_name')?.value
})

document.addEventListener('change', ({ target }) => {
  if (target.id === 'building_name') buildingNamed = !!target.value
  const name = document.getElementById('building_name')
  if (name && !buildingNamed && buildingAddressFields.some(field => target.id === 'building_address_' + field)) {
    name.value = buildingAddressFields.map(field => document.getElementById('building_address_' + field)?.value || '').join(' ')
  }
})

window.addEventListener("trix-file-accept", function (event) {
  event.preventDefault()
  alert("File attachment not supported!")
})
