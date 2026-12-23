(() => {
  const tg = window.Telegram?.WebApp;
  tg?.ready();
  tg?.expand();
  const state = { view: "home", filter: "all", query: "", selected: new Set(), tracks: [], artists: [], isAdmin: false, activeArtist: null, selectionBusy: false };
  const $ = (id) => document.getElementById(id);
  const esc = (s = "") => String(s).replace(/[&<>"']/g, c => ({ "&":"&amp;","<":"&lt;",">":"&gt;",'"':"&quot;","'":"&#39;" }[c]));
  const placeholderCover = (name = "♫") => `<div class="cover">${esc(name.slice(0,1).toUpperCase() || "♫")}</div>`;
  const imageOr = (url, name, cls = "cover") => url ? `<img class="${cls}" src="${esc(url)}" alt="" loading="lazy">` : `<div class="${cls}">${esc((name || "♫").slice(0,1).toUpperCase())}</div>`;
  const duration = (seconds) => { const n = Math.max(0, Math.floor(Number(seconds) || 0)); return `${Math.floor(n/60)}:${String(n%60).padStart(2,"0")}`; };
  const toast = (message) => { const el=$("toast"); el.textContent=message; el.classList.add("show"); setTimeout(()=>el.classList.remove("show"),2400); };
  const api = async (path, options = {}) => {
    const headers = { ...(options.headers || {}) };
    if (!(options.body instanceof FormData)) headers["Content-Type"] = "application/json";
    if (tg?.initData) headers["X-Telegram-Init-Data"] = tg.initData;
    const response = await fetch(`/api${path}`, { ...options, headers });
    if (!response.ok) { let detail="Не удалось выполнить запрос"; try { detail=(await response.json()).detail || detail; } catch {} throw new Error(detail); }
    return response;
  };
  const go = (view) => {
    if(view === "admin" && !state.isAdmin) { toast("Нет доступа к панели управления."); view = "settings"; }
    state.view = view;
    document.querySelectorAll(".view").forEach(el => el.classList.toggle("active", el.dataset.view === view));
    document.querySelectorAll(".nav-item").forEach(el => el.classList.toggle("active", el.dataset.go === view));
    $("bottomNav").classList.toggle("hidden", view === "admin" || view === "artist-detail");
    window.scrollTo({top:0,behavior:"smooth"});
    if (view === "library") renderLibrary();
    if (view === "artists") renderArtists();
    if (view === "search") renderSearch();
  };
  const addButton = (track) => {
    const added=state.selected.has(track.id);
    return `<button class="add-button ${added?"added":""}" data-add="${esc(track.id)}" aria-label="${added?"Убрать":"Добавить"}" ${state.selectionBusy?"disabled":""}>${added?"✓":"+"}</button>`;
  };
  const trackRow = (track) => `<div class="track-row">${imageOr(track.artwork_url,track.title)}<div class="track-meta"><strong>${esc(track.title)}</strong><span>${esc(track.artist_name || track.artist || "Неизвестный артист")}${track.album ? " · "+esc(track.album):""}</span></div><span class="track-duration">${duration(track.duration)}</span>${addButton(track)}</div>`;
  const artistTile = (artist) => `<button class="artist-tile" data-artist="${esc(artist.id)}">${imageOr(artist.image_url,artist.name,"artist-photo")}<strong>${esc(artist.name)}</strong></button>`;
  const renderHome = () => {
    $("newTracks").innerHTML=state.tracks.slice(0,6).map(trackRow).join("");
    $("featuredArtists").innerHTML=state.artists.slice(0,8).map(artistTile).join("");
  };
  const renderArtists = (query = "") => {
    const list=state.artists.filter(a=>a.name.toLowerCase().includes(query.toLowerCase()));
    $("artistGrid").innerHTML=list.map(a=>`<button class="artist-card" data-artist="${esc(a.id)}">${imageOr(a.image_url,a.name,"artist-placeholder")}<strong>${esc(a.name)}</strong></button>`).join("");
    $("artistEmpty").classList.toggle("hidden",list.length>0);
  };
  const renderSearch = () => {
    const q=state.query.trim().toLowerCase();
    const matches=state.tracks.filter(t=>!q || [t.title,t.artist_name,t.artist,t.album].some(v=>(v||"").toLowerCase().includes(q)));
    const artistMatches=state.artists.filter(a=>!q || a.name.toLowerCase().includes(q));
    if(state.filter==="artists") {
      $("searchResults").innerHTML=artistMatches.map(artistTile).join("");
      $("resultCount").textContent=artistMatches.length+` ${artistMatches.length===1?"артист":"артистов"}`;
    } else if(state.filter==="all") {
      const visibleArtists=q?artistMatches:artistMatches.slice(0,8);
      const artistBlock=visibleArtists.length?`<div class="search-result-group-title">Артисты</div><div class="artist-row search-artist-row">${visibleArtists.map(artistTile).join("")}</div>`:"";
      const trackBlock=matches.length?`<div class="search-result-group-title">Треки</div>${matches.map(trackRow).join("")}`:"";
      $("searchResults").innerHTML=artistBlock+trackBlock;
      const total=visibleArtists.length+matches.length;
      $("resultCount").textContent=total+` ${total===1?"результат":"результатов"}`;
    } else {
      $("searchResults").innerHTML=matches.map(trackRow).join("");
      $("resultCount").textContent=matches.length+` ${matches.length===1?"трек":"треков"}`;
    }
    $("searchCaption").textContent=q?"Результаты поиска":"Популярное в каталоге";
    $("searchEmpty").classList.toggle("hidden", $("searchResults").children.length>0);
  };
  const renderAdminCatalog = () => {
    if(!state.isAdmin) return;
    $("adminTrackCount").textContent = state.tracks.length;
    $("adminArtistCount").textContent = state.artists.length;
    $("adminTrackList").innerHTML = state.tracks.map(track => `
      <div class="admin-manage-item">
        ${imageOr(track.artwork_url,track.title)}
        <div class="track-meta"><strong>${esc(track.title)}</strong><span>${esc(track.artist_name || "Неизвестный артист")}${track.album ? " · "+esc(track.album):""}</span></div>
        <button class="danger-button" data-delete-track="${esc(track.id)}" aria-label="Удалить трек">Удалить</button>
      </div>`).join("") || '<div class="empty-state">Треков пока нет.</div>';
    $("adminArtistList").innerHTML = state.artists.map(artist => `
      <div class="admin-manage-item">
        ${imageOr(artist.image_url,artist.name,"artist-photo")}
        <div class="track-meta"><strong>${esc(artist.name)}</strong><span>${esc(artist.bio || "Исполнитель каталога")}</span></div>
        <button class="danger-button" data-delete-artist="${esc(artist.id)}" aria-label="Удалить артиста">Удалить</button>
      </div>`).join("") || '<div class="empty-state">Артистов пока нет.</div>';
  };
  const renderLibrary = () => {
    const list=state.tracks.filter(t=>state.selected.has(t.id));
    $("libraryTracks").innerHTML=list.map(trackRow).join("");
    $("libraryEmpty").classList.toggle("hidden",list.length>0);
    $("selectedCount").textContent=list.length;
    $("dockCount").textContent=`${list.length} ${list.length===1?"трек":list.length<5?"трека":"треков"}`;
    $("downloadDock").classList.toggle("visible",list.length>0);
    $("navBadge").textContent=list.length;
    $("navBadge").classList.toggle("hidden",list.length===0);
  };
  const updateSelection = async (id) => {
    if(state.selectionBusy) return;
    const previous = new Set(state.selected);
    if(state.selected.has(id)) state.selected.delete(id); else state.selected.add(id);
    state.selectionBusy = true;
    renderHome(); renderSearch(); renderLibrary();
    try {
      const response = await api("/selection",{method:"POST",body:JSON.stringify({track_ids:[...state.selected]})});
      const data = await response.json();
      state.selected = new Set(data.selected_ids || []);
    } catch(error) {
      state.selected = previous;
      toast(error.message);
    } finally {
      state.selectionBusy = false;
      renderHome(); renderSearch(); renderLibrary();
    }
  };
  const loadCatalog = async () => {
    try {
      const response=await api("/catalog");
      const data=await response.json();
      state.tracks=data.tracks || [];
      state.artists=data.artists || [];
      state.isAdmin=!!data.is_admin;
      if(data.selected_ids) state.selected=new Set(data.selected_ids);
      $("adminEntry").classList.toggle("hidden",!state.isAdmin);
      $("artistSelect").innerHTML='<option value="">Выбери артиста</option>'+state.artists.map(a=>`<option value="${esc(a.id)}">${esc(a.name)}</option>`).join("");
      renderHome(); renderArtists(); renderSearch(); renderLibrary(); renderAdminCatalog();
      $("avatarLetter").textContent=(tg?.initDataUnsafe?.user?.first_name || "M").slice(0,1).toUpperCase();
    } catch (error) {
      state.tracks = [];
      state.artists = [];
      state.selected = new Set();
      state.isAdmin = false;
      $("adminEntry").classList.add("hidden");
      $("newTracks").innerHTML = '<div class="empty-state">Не удалось подключиться к каталогу. Открой приложение через Telegram и попробуй ещё раз.</div>';
      $("featuredArtists").innerHTML = "";
      $("artistGrid").innerHTML = "";
      $("artistEmpty").classList.remove("hidden");
      $("artistEmpty").textContent = "Каталог временно недоступен.";
      $("searchResults").innerHTML = "";
      $("searchEmpty").classList.remove("hidden");
      $("searchEmpty").textContent = "Не удалось загрузить каталог.";
      renderLibrary();
      console.info("MiMusic API is unavailable:",error.message);
    }
  };
  const openArtist = async (id) => {
    let artist=state.artists.find(a=>String(a.id)===String(id));
    let tracks=state.tracks.filter(t=>String(t.artist_id)===String(id));
    if(!artist) return;
    try { const r=await api(`/artists/${encodeURIComponent(id)}`); const d=await r.json(); artist=d.artist; tracks=d.tracks||[]; } catch {}
    $("artistDetail").innerHTML=`<div class="artist-hero">${imageOr(artist.image_url,artist.name,"artist-placeholder")}<h1>${esc(artist.name)}</h1><p>${esc(artist.bio||"Исполнитель в каталоге MiMusic.")}</p></div><div class="section-heading compact"><h2>Дискография</h2><span class="muted">${tracks.length} треков</span></div><div class="track-list">${tracks.map(trackRow).join("")}</div>`;
    go("artist-detail");
  };
  document.addEventListener("click", async (event) => {
    const nav=event.target.closest("[data-go]"); if(nav){go(nav.dataset.go);return;}
    const add=event.target.closest("[data-add]"); if(add){updateSelection(add.dataset.add);return;}
    const artist=event.target.closest("[data-artist]"); if(artist){openArtist(artist.dataset.artist);return;}
    const back=event.target.closest("[data-back]"); if(back){go(back.dataset.back);return;}
    const filter=event.target.closest("[data-filter]"); if(filter){state.filter=filter.dataset.filter;document.querySelectorAll(".filter-chip").forEach(b=>b.classList.toggle("selected",b===filter));renderSearch();return;}
    const adminTab=event.target.closest("[data-admin-tab]"); if(adminTab){document.querySelectorAll("[data-admin-tab]").forEach(b=>b.classList.toggle("selected",b===adminTab));$("trackForm").classList.toggle("hidden",adminTab.dataset.adminTab!=="track");$("artistForm").classList.toggle("hidden",adminTab.dataset.adminTab!=="artist");$("adminCatalog").classList.toggle("hidden",adminTab.dataset.adminTab!=="catalog");if(adminTab.dataset.adminTab==="catalog")renderAdminCatalog();return;}
    const deleteTrack=event.target.closest("[data-delete-track]"); if(deleteTrack){const id=deleteTrack.dataset.deleteTrack;if(!confirm("Удалить этот трек из общего каталога? Он также исчезнет из подборок пользователей."))return;deleteTrack.disabled=true;api(`/admin/tracks/${encodeURIComponent(id)}`,{method:"DELETE"}).then(async response=>{const data=await response.json();toast(data.message||"Трек удалён");await loadCatalog();}).catch(error=>{toast(error.message);deleteTrack.disabled=false;});return;}
    const deleteArtist=event.target.closest("[data-delete-artist]"); if(deleteArtist){const id=deleteArtist.dataset.deleteArtist;if(!confirm("Удалить артиста? Это возможно, только если у него нет треков."))return;deleteArtist.disabled=true;api(`/admin/artists/${encodeURIComponent(id)}`,{method:"DELETE"}).then(async response=>{const data=await response.json();toast(data.message||"Артист удалён");await loadCatalog();}).catch(error=>{toast(error.message);deleteArtist.disabled=false;});return;}
  });
  $("catalogSearch").addEventListener("input",e=>{state.query=e.target.value;renderSearch();});
  $("artistSearch").addEventListener("input",e=>renderArtists(e.target.value));
  $("clearSelection").addEventListener("click",async()=>{
    if(state.selectionBusy) return;
    const previous = new Set(state.selected);
    state.selected.clear(); state.selectionBusy = true;
    renderHome(); renderSearch(); renderLibrary();
    try {
      const response = await api("/selection",{method:"POST",body:JSON.stringify({track_ids:[]})});
      const data = await response.json();
      state.selected = new Set(data.selected_ids || []);
    } catch(error) {
      state.selected = previous;
      toast(error.message);
    } finally {
      state.selectionBusy = false;
      renderHome(); renderSearch(); renderLibrary();
    }
  });
  $("downloadButton").addEventListener("click",async()=>{
    if(!state.selected.size)return;
    const button=$("downloadButton");button.disabled=true;button.textContent="Собираем ZIP…";
    try {
      const response=await api("/export",{method:"POST",body:JSON.stringify({track_ids:[...state.selected]})});
      const blob=await response.blob();const url=URL.createObjectURL(blob);const a=document.createElement("a");a.href=url;a.download="MiMusic-Library.zip";document.body.appendChild(a);a.click();a.remove();setTimeout(()=>URL.revokeObjectURL(url),30000);
      state.selected.clear();renderLibrary();renderHome();renderSearch();toast("ZIP готов. Импортируй его в MiMusic на iPhone.");
    } catch(error){toast(error.message);}
    finally{button.disabled=false;button.innerHTML='Скачать ZIP <span>↓</span>';}
  });
  $("trackForm").addEventListener("submit",async e=>{
    e.preventDefault();const form=e.currentTarget;const button=form.querySelector("button[type=submit]");button.disabled=true;
    try{const response=await api("/admin/tracks",{method:"POST",body:new FormData(form)});const result=await response.json();toast(result.message||"Трек опубликован");form.reset();await loadCatalog();}
    catch(error){toast(error.message);}finally{button.disabled=false;}
  });
  $("artistForm").addEventListener("submit",async e=>{
    e.preventDefault();const form=e.currentTarget;const button=form.querySelector("button[type=submit]");button.disabled=true;
    try{const response=await api("/admin/artists",{method:"POST",body:new FormData(form)});const result=await response.json();toast(result.message||"Артист добавлен");form.reset();await loadCatalog();}
    catch(error){toast(error.message);}finally{button.disabled=false;}
  });
  $("helpButton").addEventListener("click",()=>toast("Скачай ZIP и открой его через MiMusic → Настройки → Импорт из MiMusic Bot."));
  $("aboutButton").addEventListener("click",()=>toast("MiMusic — твоя музыкальная библиотека."));
  $("profileButton").addEventListener("click",()=>toast(tg?.initDataUnsafe?.user?.first_name || "Добро пожаловать в MiMusic"));
  document.addEventListener("keydown",e=>{if((e.metaKey||e.ctrlKey)&&e.key.toLowerCase()==="k"){e.preventDefault();go("search");$("catalogSearch").focus();}});
  loadCatalog();
})();