/* app.js — main social controller, routing, theme, modals, and events */

const App = (() => {
  let currentUser = null;
  let filtro = 'todas';
  let searchQuery = '';
  let sortMode = 'recientes';
  let profileTab = 'mis';
  let privSel = 'pub';
  let pullOpen = false;
  let pendingCoords = null;
  let pendingPhoto = null;
  let activeDetailId = null;
  let regPaletteIdx = 0;

  /* ── Init on DOM ready ── */
  function bootstrap() {
    initTheme();
    UI.populateMunicipioSelects();
    UI.renderLoginProfiles();

    const savedUid = localStorage.getItem('dtc_session_uid');
    if (savedUid && getUser(savedUid)) {
      login(savedUid);
    }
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

  /* ── Login / Register / Logout ── */
  function login(uid) {
    currentUser = getUser(uid);
    localStorage.setItem('dtc_session_uid', currentUser.id);
    document.getElementById('s-login').classList.remove('active');
    document.getElementById('s-app').classList.add('active');
    UI.applyUser(currentUser);
    showView('lista');
    renderAll();
    updateNotifDot();
  }

  function logout() {
    currentUser = null;
    localStorage.removeItem('dtc_session_uid');
    closeAllModals();
    document.getElementById('s-app').classList.remove('active');
    document.getElementById('s-login').classList.add('active');
    toggleRegisterPane(false);
    UI.renderLoginProfiles();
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
    const municipio = document.getElementById('reg-mun').value;
    const bio = document.getElementById('reg-bio').value.trim();
    const err = document.getElementById('reg-error');

    if (name.length < 2) {
      err.textContent = 'Introduce un nombre de al menos 2 caracteres.';
      err.style.display = 'block';
      return;
    }

    const user = registerUser({ name, municipio, bio, paletteIdx: regPaletteIdx });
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
    if (!currentUser) {
      UI.renderLoginProfiles();
    } else {
      currentUser = getUser(currentUser.id);
      UI.applyUser(currentUser);
      renderAll();
    }
  }

  /* ── View Routing ── */
  function showView(v) {
    document.querySelectorAll('.view').forEach(el => el.classList.remove('active'));
    document.querySelectorAll('.bn-item, .dn-item').forEach(b => b.classList.remove('active'));

    const viewEl = document.getElementById('v-' + v);
    if (viewEl) viewEl.classList.add('active');

    const bn = document.getElementById('bn-' + v);
    if (bn) bn.classList.add('active');
    const dn = document.getElementById('dn-' + v);
    if (dn) dn.classList.add('active');

    if (v === 'lista') UI.renderLista(filtro, searchQuery, sortMode);
    if (v === 'stats') UI.renderStats();
    if (v === 'perfil') UI.renderPerfil(profileTab);
    if (v === 'mapa') {
      UI.renderPullCards();
      setTimeout(() => {
        AppMap.init();
      }, 40);
    }
  }

  function renderAll() {
    if (!currentUser) return;
    UI.renderLista(filtro, searchQuery, sortMode);
    UI.renderPullCards();
    UI.renderPerfil(profileTab);
    if (document.getElementById('v-stats')?.classList.contains('active')) {
      UI.renderStats();
    }
    if (activeDetailId && document.getElementById('detail-sheet')?.classList.contains('open')) {
      const r = getReportById(activeDetailId);
      if (r) UI.renderDetailModal(r);
    }
    if (typeof AppMap !== 'undefined') AppMap.refreshColors();
    updateNotifDot();
  }

  /* ── Feed Search, Sort & Filter ── */
  function filtrar(btn, cat) {
    document.querySelectorAll('#v-lista .fil').forEach(b => b.classList.remove('on'));
    if (btn) btn.classList.add('on');
    filtro = cat;
    UI.renderLista(filtro, searchQuery, sortMode);
    if (typeof AppMap !== 'undefined' && AppMap.setFilter) {
      AppMap.setFilter(cat);
    }
  }

  function setSearch(q) {
    searchQuery = q || '';
    UI.renderLista(filtro, searchQuery, sortMode);
  }

  function setSort(mode) {
    sortMode = mode || 'recientes';
    UI.renderLista(filtro, searchQuery, sortMode);
  }

  /* ── Social Actions ── */
  function apoyo(id) {
    if (!currentUser) return;
    const res = toggleSupport(id, currentUser.id);
    if (!res) return;
    renderAll();
  }

  function toggleBookmarkAction(id) {
    if (!currentUser) return;
    const saved = toggleBookmark(currentUser.id, id);
    currentUser = getUser(currentUser.id);
    showToast(saved ? 'Guardado en tu perfil' : 'Eliminado de guardados');
    renderAll();
  }

  function shareReport(id) {
    const r = getReportById(id);
    if (!r) return;
    const text = `${r.titulo} (${r.municipio}) — DenunciaTuCalle Huelva`;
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
    closeAllModals();
    document.getElementById('modal-bg').classList.add('open');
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
    if (!currentUser || !activeDetailId) return;
    const input = document.getElementById('comment-input');
    const text = (input.value || '').trim();
    if (!text) return;

    addComment(activeDetailId, currentUser, text);
    input.value = '';
    const r = getReportById(activeDetailId);
    if (r) UI.renderDetailModal(r);
    renderAll();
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
    const municipio = document.getElementById('ep-mun').value;
    const bio = document.getElementById('ep-bio').value.trim();
    if (name.length < 2) {
      showToast('El nombre debe tener al menos 2 caracteres');
      return;
    }
    currentUser = updateUserProfile(currentUser.id, { name, municipio, bio });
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
    if (!currentUser) return;
    const all = getAll(currentUser.id);
    const hasActivity = all.some(r =>
      r.uid === currentUser.id && Array.isArray(r.comentarios) && r.comentarios.some(c => c.uid !== currentUser.id)
    );
    const dot = document.getElementById('notif-dot');
    if (dot) dot.classList.toggle('on', hasActivity);
  }

  /* ── Map Helpers ── */
  function togglePull() {
    pullOpen = !pullOpen;
    document.getElementById('pull-panel').classList.toggle('open', pullOpen);
  }

  function focusOnMap(reportId) {
    const r = getReportById(reportId);
    if (!r) return;
    showView('mapa');
    setTimeout(() => {
      if (typeof AppMap !== 'undefined' && AppMap.focusIncidence) {
        AppMap.focusIncidence(r);
      }
    }, 150);
  }

  /* ── New Report Composer ── */
  function openSheet() {
    const err = document.getElementById('form-error');
    if (err) err.style.display = 'none';
    openModal('sheet');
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
        showToast('Ubicación GPS añadida');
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

  function reportAtCoords(mun, coords) {
    pendingCoords = coords || AppMap.getPendingCoords();
    const resolvedMun = mun || AppMap.getPendingMun();

    if (resolvedMun) {
      const select = document.getElementById('f-mun');
      let matchedOpt = '';
      for (let i = 0; i < select.options.length; i++) {
        const optText = select.options[i].text;
        const a = (optText || '').toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/[^a-z]/g, '');
        const b = (resolvedMun || '').toLowerCase().normalize('NFD').replace(/[\u0300-\u036f]/g, '').replace(/[^a-z]/g, '');
        if (a === b || a.includes(b) || b.includes(a)) {
          matchedOpt = optText;
          break;
        }
      }
      if (matchedOpt) select.value = matchedOpt;
    }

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
    const mun = document.getElementById('f-mun').value;
    const dir = document.getElementById('f-dir').value.trim();
    const desc = document.getElementById('f-desc').value.trim();
    const err = document.getElementById('form-error');

    if (!tipo || !cat || !urg || !mun) {
      err.textContent = 'Completa los campos obligatorios (*): título, categoría, urgencia y municipio.';
      err.style.display = 'block';
      return;
    }
    err.style.display = 'none';

    const report = {
      id: 'u' + Date.now(),
      titulo: tipo,
      cat,
      municipio: mun,
      dir: dir || mun,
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
    ['f-tipo', 'f-cat', 'f-urg', 'f-mun', 'f-dir', 'f-desc'].forEach(id => {
      const el = document.getElementById(id);
      if (el) el.value = '';
    });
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
    toggleTheme,
    toggleRegisterPane,
    selectRegPalette,
    submitRegister,
    onUsersUpdated,
    showView,
    filtrar,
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
