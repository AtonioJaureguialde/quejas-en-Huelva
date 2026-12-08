/* app.js — main social controller, public landing, routing, theme, modals, and events */

const App = (() => {
  let currentUser = null;
  let filtro = 'todas';
  let catFilter = 'todas';
  let searchQuery = '';
  let sortMode = 'recientes';
  let profileTab = 'mis';
  let privSel = 'pub';
  let pullOpen = false;
  let pendingCoords = null;
  let pendingPhoto = null;
  let activeDetailId = null;
  let regPaletteIdx = 0;
  let pendingAuthAction = null;

  /* ── Init on DOM ready ── */
  function bootstrap() {
    initTheme();
    UI.populateMunicipioSelects();
    UI.renderLoginProfiles();

    const savedUid = localStorage.getItem('dtc_session_uid');
    if (savedUid && USERS[savedUid]) {
      currentUser = getUser(savedUid);
      UI.applyUser(currentUser);
    } else {
      UI.applyUser(null);
    }

    showView('landing');
    renderAll();
    updateNotifDot();
    GEO.load().then(() => { backfillMunIds(); UI.populateMunicipioSelects(); renderAll(); AppMap.init(); });
  }

  /* ── Theme ── */
  function initTheme() {
    const saved = localStorage.getItem('dtc_theme');
    const prefersDark = window.matchMedia && window.matchMedia('(prefers-color-scheme: dark)').matches;
    const theme = saved || (prefersDark ? 'dark' : 'light');
    applyTheme(theme);
  }

  function applyTheme(theme) {
    document.documentElement.setAttribute('data-theme', theme);
    const meta = document.querySelector('meta[name="theme-color"]');
    if (meta) meta.setAttribute('content', theme === 'dark' ? '#09090b' : '#f8fafc');
    const ico = document.getElementById('theme-ico');
    if (ico) {
      ico.innerHTML = theme === 'dark'
        ? '<circle cx="12" cy="12" r="4"/><path d="M12 2v2M12 20v2M4.93 4.93l1.41 1.41M17.66 17.66l1.41 1.41M2 12h2M20 12h2M4.93 19.07l1.41-1.41M17.66 6.34l1.41-1.41"/>'
        : '<path d="M21 12.79A9 9 0 1 1 11.21 3 7 7 0 0 0 21 12.79z"/>';
    }
  }

  function toggleTheme() {
    const current = document.documentElement.getAttribute('data-theme') || 'light';
    const next = current === 'dark' ? 'light' : 'dark';
    localStorage.setItem('dtc_theme', next);
    applyTheme(next);
  }

  /* ── Auth Modal / Login / Register / Logout ── */
  function openAuthModal() {
    toggleRegisterPane(false);
    UI.renderLoginProfiles();
    openModal('auth-sheet');
  }

  function openAccountOrProfile() {
    if (currentUser) {
      showView('perfil');
    } else {
      openAuthModal();
    }
  }

  function requireAuth(actionFn) {
    if (currentUser) {
      actionFn();
      return;
    }
    pendingAuthAction = actionFn;
    openAuthModal();
    showToast('Elige o crea un perfil para participar');
  }

  function login(uid) {
    currentUser = getUser(uid);
    localStorage.setItem('dtc_session_uid', currentUser.id);
    UI.applyUser(currentUser);
    closeAllModals();
    renderAll();
    updateNotifDot();
    if (typeof AppMap !== 'undefined') AppMap.renderPins();

    if (typeof pendingAuthAction === 'function') {
      const fn = pendingAuthAction;
      pendingAuthAction = null;
      fn();
    }
  }

  function logout() {
    currentUser = null;
    localStorage.removeItem('dtc_session_uid');
    pendingAuthAction = null;
    closeAllModals();
    UI.applyUser(null);
    showView('landing');
    renderAll();
    if (typeof AppMap !== 'undefined') AppMap.renderPins();
    showToast('Sesión cerrada');
  }

  function toggleRegisterPane(show) {
    document.getElementById('login-select-pane').style.display = show ? 'none' : 'block';
    document.getElementById('login-register-pane').style.display = show ? 'block' : 'none';
    const err = document.getElementById('reg-error');
    if (err) err.style.display = 'none';
  }

  function selectRegPalette(idx) {
    regPaletteIdx = idx;
    document.querySelectorAll('#reg-palettes .swatch').forEach(el => {
      el.classList.toggle('sel', Number(el.dataset.idx) === idx);
    });
  }

  function submitRegister() {
    const name = document.getElementById('reg-name').value.trim();
    const geo = GeoPicker.get('reg');
    const bio = document.getElementById('reg-bio').value.trim();
    const err = document.getElementById('reg-error');

    if (name.length < 2) {
      err.textContent = 'Introduce un nombre de al menos 2 caracteres.';
      err.style.display = 'block';
      return;
    }

    const user = registerUser({ name, municipio: geo ? geo.municipio : '', munId: geo ? geo.munId : null, bio, paletteIdx: regPaletteIdx });
    if (user) {
      document.getElementById('reg-name').value = '';
      document.getElementById('reg-bio').value = '';
      toggleRegisterPane(false);
      UI.renderLoginProfiles();
      login(user.id);
      showToast(`¡Bienvenido, ${user.name}!`);
    }
  }

  function onUsersUpdated() {
    UI.renderLoginProfiles();
    if (currentUser) {
      currentUser = getUser(currentUser.id);
      UI.applyUser(currentUser);
      renderAll();
    }
  }

  /* ── View & Section Routing ── */
  function showView(v) {
    document.querySelectorAll('.view').forEach(el => el.classList.remove('active'));
    const viewEl = document.getElementById('v-' + v);
    if (viewEl) viewEl.classList.add('active');

    if (v === 'perfil' && currentUser) {
      UI.renderPerfil(profileTab);
      document.querySelectorAll('.dn-item, .bn-item').forEach(b => b.classList.remove('active'));
      const bp = document.getElementById('bn-perfil');
      if (bp) bp.classList.add('active');
    } else if (v === 'landing') {
      setTimeout(() => {
        if (typeof AppMap !== 'undefined') AppMap.init();
      }, 40);
    }
  }

  function goToSection(secId) {
    showView('landing');
    document.querySelectorAll('.dn-item, .bn-item').forEach(b => b.classList.remove('active'));

    const navMap = {
      'sec-mapa': ['dn-inicio', 'bn-mapa'],
      'sec-feed': ['bn-feed'],
      'sec-tendencias': ['bn-feed'],
      'sec-comunidad': ['dn-stats', 'bn-stats'],
      'sec-sobre': ['dn-sobre', 'bn-feed'],
      'sec-como-funciona': ['dn-como', 'bn-feed'],
      'sec-faq': ['dn-faq', 'bn-feed']
    };
    (navMap[secId] || []).forEach(id => {
      const el = document.getElementById(id);
      if (el) el.classList.add('active');
    });

    const target = document.getElementById(secId);
    const scroller = document.getElementById('landing-scroll');
    if (target && scroller) {
      const top = target.offsetTop - 8;
      scroller.scrollTo({ top: Math.max(0, top), behavior: 'smooth' });
    }
  }

  function renderAll() {
    UI.renderPulseStrip();
    UI.renderLista(filtro, searchQuery, sortMode, catFilter);
    UI.renderLandingSidebar(catFilter);
    UI.renderPullCards();
    UI.renderStats();
    if (currentUser) UI.renderPerfil(profileTab);
    if (activeDetailId && document.getElementById('detail-sheet')?.classList.contains('open')) {
      const r = getReportById(activeDetailId);
      if (r) UI.renderDetailModal(r);
    }
    if (typeof AppMap !== 'undefined') AppMap.refreshColors();
    updateNotifDot();
  }

  /* ── Feed Search, Sort & Filter ── */
  function filtrar(btn, status) {
    document.querySelectorAll('#sec-feed .fil').forEach(b => b.classList.remove('on'));
    if (btn) btn.classList.add('on');
    filtro = status;
    UI.renderLista(filtro, searchQuery, sortMode, catFilter);
    if (typeof AppMap !== 'undefined' && AppMap.setFilter) {
      AppMap.setFilter(status);
    }
  }

  function setCatFilter(cat) {
    catFilter = (catFilter === cat && cat !== 'todas') ? 'todas' : cat;
    UI.renderLista(filtro, searchQuery, sortMode, catFilter);
    UI.renderLandingSidebar(catFilter);
  }

  function setSearch(q) {
    searchQuery = q || '';
    UI.renderLista(filtro, searchQuery, sortMode, catFilter);
  }

  function setSort(mode) {
    sortMode = mode || 'recientes';
    UI.renderLista(filtro, searchQuery, sortMode, catFilter);
  }

  /* ── Social Actions ── */
  function apoyo(id) {
    requireAuth(() => {
      const res = toggleSupport(id, currentUser.id);
      if (res) renderAll();
    });
  }

  function toggleBookmarkAction(id) {
    requireAuth(() => {
      const saved = toggleBookmark(currentUser.id, id);
      currentUser = getUser(currentUser.id);
      showToast(saved ? 'Guardado en tu perfil' : 'Eliminado de guardados');
      renderAll();
    });
  }

  function shareReport(id) {
    const r = getReportById(id);
    if (!r) return;
    const text = `${r.titulo} (${r.municipio}) — DenunciaTuCalle`;
    const url = window.location.href.split('#')[0];

    if (navigator.share) {
      navigator.share({ title: r.titulo, text, url }).catch(() => {});
    } else if (navigator.clipboard && navigator.clipboard.writeText) {
      navigator.clipboard.writeText(`${text}\n${url}`)
        .then(() => showToast('Enlace copiado al portapapeles'))
        .catch(() => showToast('Listo para compartir'));
    } else {
      showToast('Incidencia lista para compartir');
    }
  }

  function confirmDeleteReport(id) {
    const r = getReportById(id);
    if (!r || !currentUser || r.uid !== currentUser.id) return;
    if (confirm(`¿Eliminar tu incidencia "${r.titulo}"?`)) {
      deleteReport(id);
      if (activeDetailId === id) closeAllModals();
      showToast('Incidencia eliminada');
      renderAll();
      if (typeof AppMap !== 'undefined') AppMap.renderPins();
    }
  }

  /* ── Modals Manager ── */
  function closeAllModals() {
    document.getElementById('modal-bg').classList.remove('open');
    document.querySelectorAll('.sheet').forEach(s => s.classList.remove('open'));
    clearPendingCoords();
  }

  function openModal(sheetId) {
    document.getElementById('modal-bg').classList.add('open');
    document.querySelectorAll('.sheet').forEach(s => s.classList.remove('open'));
    const el = document.getElementById(sheetId);
    if (el) el.classList.add('open');
  }

  /* ── Detail + Comments ── */
  function openDetail(id) {
    const r = getReportById(id);
    if (!r) return;
    activeDetailId = id;
    UI.renderDetailModal(r);
    openModal('detail-sheet');
  }

  function submitComment() {
    requireAuth(() => {
      if (!activeDetailId) return;
      const input = document.getElementById('comment-input');
      const text = (input.value || '').trim();
      if (!text) return;

      addComment(activeDetailId, currentUser, text);
      input.value = '';
      const r = getReportById(activeDetailId);
      if (r) UI.renderDetailModal(r);
      renderAll();
    });
  }

  function removeComment(reportId, commentId) {
    deleteComment(reportId, commentId);
    const r = getReportById(reportId);
    if (r) UI.renderDetailModal(r);
    renderAll();
  }

  /* ── User Profiles & Notifications ── */
  function setProfileTab(tab) {
    profileTab = tab;
    UI.renderPerfil(profileTab);
  }

  function openUserProfile(uid) {
    if (!uid) return;
    if (currentUser && uid === currentUser.id) {
      closeAllModals();
      showView('perfil');
      return;
    }
    UI.renderPublicProfileModal(uid);
    openModal('profile-sheet');
  }

  function openEditProfile() {
    if (!currentUser) return;
    UI.renderEditProfileModal();
    openModal('profile-sheet');
  }

  function saveEditedProfile() {
    if (!currentUser) return;
    const name = document.getElementById('ep-name').value.trim();
    const geo = GeoPicker.get('ep');
    const bio = document.getElementById('ep-bio').value.trim();
    if (name.length < 2) {
      showToast('El nombre debe tener al menos 2 caracteres');
      return;
    }
    currentUser = updateUserProfile(currentUser.id, { name, municipio: geo ? geo.municipio : '', munId: geo ? geo.munId : null, bio });
    UI.applyUser(currentUser);
    closeAllModals();
    renderAll();
    showToast('Perfil actualizado');
  }

  function openNotifs() {
    if (!currentUser) return;
    UI.renderNotifsModal();
    openModal('notifs-sheet');
    const dot = document.getElementById('notif-dot');
    if (dot) dot.classList.remove('on');
  }

  function updateNotifDot() {
    const dot = document.getElementById('notif-dot');
    if (!dot) return;
    if (!currentUser) {
      dot.classList.remove('on');
      return;
    }
    const all = getAll(currentUser.id);
    const hasActivity = all.some(r =>
      r.uid === currentUser.id && Array.isArray(r.comentarios) && r.comentarios.some(c => c.uid !== currentUser.id)
    );
    dot.classList.toggle('on', hasActivity);
  }

  /* ── Map Helpers ── */
  function togglePull() {
    pullOpen = !pullOpen;
    document.getElementById('pull-panel').classList.toggle('open', pullOpen);
  }

  function focusOnMap(reportId) {
    const r = getReportById(reportId);
    if (!r) return;
    goToSection('sec-mapa');
    setTimeout(() => {
      if (typeof AppMap !== 'undefined' && AppMap.focusIncidence) {
        AppMap.focusIncidence(r);
      }
    }, 180);
  }

  /* ── New Report Composer ── */
  function openSheet() {
    requireAuth(() => {
      const err = document.getElementById('form-error');
      if (err) err.style.display = 'none';
      openModal('sheet');
    });
  }

  /** Reporte rápido del hero: pasa título y categoría al formulario completo. */
  function quickReport() {
    const t = document.getElementById('qr-title').value.trim();
    const c = document.getElementById('qr-cat').value;
    requireAuth(() => {
      const err = document.getElementById('form-error');
      if (err) err.style.display = 'none';
      openModal('sheet');
      if (t) document.getElementById('f-tipo').value = t;
      if (c) document.getElementById('f-cat').value = c;
      document.getElementById('qr-title').value = '';
      document.getElementById('qr-cat').value = '';
    });
  }

  function clearPendingCoords() {
    pendingCoords = null;
    const el = document.getElementById('f-coords-indicator');
    if (el) el.style.display = 'none';
  }

  function useGPS() {
    if (!navigator.geolocation) {
      showToast('Tu navegador no soporta geolocalización');
      return;
    }
    showToast('Obteniendo ubicación…');
    navigator.geolocation.getCurrentPosition(
      (pos) => {
        pendingCoords = [pos.coords.longitude, pos.coords.latitude];
        document.getElementById('f-coords-text').textContent =
          `Ubicación GPS: [${pendingCoords[0].toFixed(5)}, ${pendingCoords[1].toFixed(5)}]`;
        document.getElementById('f-coords-indicator').style.display = 'flex';
        const m = GEO.ready ? GEO.locate(pendingCoords[0], pendingCoords[1]) : null;
        if (m) { GeoPicker.set('f', m.id); showToast('Ubicación GPS añadida · ' + m.name); }
        else showToast('Ubicación GPS añadida');
      },
      () => {
        showToast('No se pudo obtener el GPS. Revisa los permisos.');
      },
      { enableHighAccuracy: true, timeout: 8000 }
    );
  }

  function handlePhotoSelect(event) {
    const file = event.target?.files?.[0];
    if (!file) return;
    const reader = new FileReader();
    reader.onload = (e) => {
      const img = new Image();
      img.onload = () => {
        const maxDim = 800;
        let w = img.width;
        let h = img.height;
        if (w > maxDim || h > maxDim) {
          if (w > h) { h = Math.round((h * maxDim) / w); w = maxDim; }
          else { w = Math.round((w * maxDim) / h); h = maxDim; }
        }
        const canvas = document.createElement('canvas');
        canvas.width = w;
        canvas.height = h;
        const ctx = canvas.getContext('2d');
        ctx.drawImage(img, 0, 0, w, h);
        pendingPhoto = canvas.toDataURL('image/jpeg', 0.72);
        document.getElementById('photo-preview-img').src = pendingPhoto;
        document.getElementById('photo-preview-wrap').classList.add('on');
      };
      img.src = e.target.result;
    };
    reader.readAsDataURL(file);
  }

  function clearPhoto() {
    pendingPhoto = null;
    const input = document.getElementById('f-photo');
    if (input) input.value = '';
    const wrap = document.getElementById('photo-preview-wrap');
    if (wrap) wrap.classList.remove('on');
  }

  function reportAtCoords(munId, coords) {
    pendingCoords = coords || AppMap.getPendingCoords();
    const id = munId || AppMap.getPendingMun();
    if (id) GeoPicker.set('f', id);

    if (pendingCoords) {
      document.getElementById('f-coords-text').textContent =
        `Coordenadas: [${pendingCoords[0].toFixed(5)}, ${pendingCoords[1].toFixed(5)}]`;
      document.getElementById('f-coords-indicator').style.display = 'flex';
    }

    openSheet();
  }

  function selPriv(v) {
    privSel = v;
    document.getElementById('p-pub').classList.toggle('sel', v === 'pub');
    document.getElementById('p-anon').classList.toggle('sel', v === 'anon');
    document.getElementById('p-pub').setAttribute('aria-checked', v === 'pub');
    document.getElementById('p-anon').setAttribute('aria-checked', v === 'anon');
  }

  function enviar() {
    if (!currentUser) return;
    const tipo = document.getElementById('f-tipo').value.trim();
    const cat = document.getElementById('f-cat').value;
    const urg = document.getElementById('f-urg').value;
    const geo = GeoPicker.get('f');
    const dir = document.getElementById('f-dir').value.trim();
    const desc = document.getElementById('f-desc').value.trim();
    const err = document.getElementById('form-error');

    if (!tipo || !cat || !urg || !geo) {
      err.textContent = 'Completa los campos obligatorios (*): título, categoría, gravedad y municipio.';
      err.style.display = 'block';
      return;
    }
    err.style.display = 'none';

    const report = {
      id: 'u' + Date.now(),
      titulo: tipo,
      cat,
      municipio: geo.municipio,
      munId: geo.munId,
      localidad: geo.localidad || '',
      dir: dir || geo.localidad || geo.municipio,
      desc: desc || 'Sin descripción adicional.',
      status: 'nueva',
      urgencia: urg,
      fecha: nowStr(),
      createdAt: Date.now(),
      anon: privSel === 'anon',
      uid: currentUser.id,
      authorName: currentUser.name,
      authorInitials: currentUser.initials,
      authorBg: currentUser.bg,
      authorFg: currentUser.fg,
      apoyos: 0,
      apoyadosPor: [],
      comentarios: [],
      coords: pendingCoords,
      imagen: pendingPhoto || null,
      aprobada: false
    };

    createReport(report);
    closeAllModals();
    ['f-tipo', 'f-cat', 'f-urg', 'f-dir', 'f-desc'].forEach(id => {
      const el = document.getElementById(id);
      if (el) el.value = '';
    });
    GeoPicker.clear('f');
    clearPhoto();
    selPriv('pub');
    showToast('Incidencia enviada — pendiente de moderación');
    renderAll();
    if (typeof AppMap !== 'undefined') AppMap.renderPins();
  }

  /* ── Toast ── */
  function showToast(msg) {
    const t = document.getElementById('toast');
    if (!t) return;
    t.querySelector('span').textContent = msg;
    t.classList.add('show');
    clearTimeout(t._t);
    t._t = setTimeout(() => t.classList.remove('show'), 3200);
  }

  document.addEventListener('DOMContentLoaded', bootstrap);

  return {
    get currentUser() { return currentUser; },
    login,
    logout,
    openAuthModal,
    openAccountOrProfile,
    toggleTheme,
    toggleRegisterPane,
    selectRegPalette,
    submitRegister,
    onUsersUpdated,
    showView,
    goToSection,
    filtrar,
    setCatFilter,
    setSearch,
    setSort,
    apoyo,
    toggleBookmark: toggleBookmarkAction,
    shareReport,
    confirmDeleteReport,
    openDetail,
    submitComment,
    removeComment,
    setProfileTab,
    openUserProfile,
    openEditProfile,
    saveEditedProfile,
    openNotifs,
    togglePull,
    focusOnMap,
    openSheet,
    closeAllModals,
    closeSheet: closeAllModals,
    useGPS,
    quickReport,
    handlePhotoSelect,
    clearPhoto,
    selPriv,
    enviar,
    mapaSearch: q => AppMap.search(q),
    reportAtCoords,
    clearPendingCoords,
    showDetailedIncidence: openDetail,
    renderAll
  };
})();
