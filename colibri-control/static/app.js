const state = {
  view: 'overview',
  overview: null,
  server: null,
  models: null,
  relay: null,
  jobId: null,
  jobOffset: 0,
  jobStatus: null,
  timers: {},
};

const $ = (selector, root = document) => root.querySelector(selector);
const $$ = (selector, root = document) => [...root.querySelectorAll(selector)];

const titles = {
  overview: ['Обзор', 'Состояние colibri, моделей и relay'],
  server: ['Сервер', 'Железо, службы и движок'],
  models: ['Нейросети', 'Установка, загрузка и доступ к моделям'],
  relay: ['Relay', 'Пользователи и доступ к серверу'],
  logs: ['Логи', 'Прокси, движок и панель'],
  settings: ['Настройки', 'Пути, службы и конфигурация'],
};

function esc(value) {
  return String(value ?? '')
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;')
    .replaceAll("'", '&#39;');
}

function fmtBytes(value) {
  if (!value) return '0 Б';
  const units = ['Б', 'КБ', 'МБ', 'ГБ', 'ТБ'];
  let size = Number(value);
  let index = 0;
  while (size >= 1024 && index < units.length - 1) {
    size /= 1024;
    index += 1;
  }
  return `${size.toFixed(index === 0 ? 0 : 1)} ${units[index]}`;
}

function fmtUptime(seconds) {
  if (!seconds) return '—';
  const days = Math.floor(seconds / 86400);
  const hours = Math.floor((seconds % 86400) / 3600);
  const minutes = Math.floor((seconds % 3600) / 60);
  if (days) return `${days} д ${hours} ч`;
  if (hours) return `${hours} ч ${minutes} мин`;
  return `${minutes} мин`;
}

function fmtDate(seconds) {
  if (!seconds) return '—';
  return new Date(seconds * 1000).toLocaleString('ru-RU', {
    day: '2-digit', month: '2-digit', hour: '2-digit', minute: '2-digit',
  });
}

async function api(path, options = {}) {
  const response = await fetch(path, {
    headers: { 'Content-Type': 'application/json' },
    cache: 'no-store',
    ...options,
  });
  let data;
  try {
    data = await response.json();
  } catch {
    data = { ok: false, error: `HTTP ${response.status}` };
  }
  if (!response.ok || data.ok === false) {
    throw new Error(data.error || `HTTP ${response.status}`);
  }
  return data;
}

let toastTimer = null;
function toast(message, kind = '') {
  const element = $('#toast');
  element.textContent = message;
  element.className = `toast ${kind}`;
  element.hidden = false;
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => { element.hidden = true; }, 5200);
}

function showModal(title, sub, secret) {
  $('#modal-title').textContent = title;
  $('#modal-sub').textContent = sub || '';
  $('#modal-secret').textContent = secret || '';
  $('#modal-secret').hidden = !secret;
  $('#modal-copy').hidden = !secret;
  $('#modal').hidden = false;
}

$('#modal-close').addEventListener('click', () => { $('#modal').hidden = true; });
$('#modal').addEventListener('click', (event) => {
  if (event.target === $('#modal')) $('#modal').hidden = true;
});
$('#modal-copy').addEventListener('click', async () => {
  const text = $('#modal-secret').textContent;
  if (!text) return;
  try {
    await navigator.clipboard.writeText(text);
    toast('Скопировано', 'ok');
  } catch {
    toast('Не удалось скопировать', 'err');
  }
});

async function copy(text) {
  try {
    await navigator.clipboard.writeText(String(text));
    toast('Скопировано', 'ok');
  } catch {
    toast('Не удалось скопировать', 'err');
  }
}

function setView(view) {
  state.view = view;
  $$('.nav-item').forEach((item) => item.classList.toggle('active', item.dataset.view === view));
  $$('.view').forEach((item) => item.classList.toggle('active', item.id === `view-${view}`));
  const [title, sub] = titles[view];
  $('#page-title').textContent = title;
  $('#page-sub').textContent = sub;
  if (view === 'overview') loadOverview();
  if (view === 'server') loadServer();
  if (view === 'models') loadModels();
  if (view === 'relay') loadRelay();
  if (view === 'logs') loadLogs();
  if (view === 'settings') loadSettings();
}

$$('.nav-item').forEach((item) => {
  item.addEventListener('click', () => setView(item.dataset.view));
});
$$('[data-goto]').forEach((item) => {
  item.addEventListener('click', (event) => {
    event.preventDefault();
    setView(item.dataset.goto);
  });
});

// ------------------------------------------------------------------ overview

function renderOverview() {
  const data = state.overview;
  if (!data) return;
  const proxy = data.proxy || {};
  const models = data.models || {};
  const system = data.system || {};
  const relay = data.relay || {};
  const ok = proxy.ok !== false;
  const online = relay.device && relay.device.online;

  $('#overview-cards').innerHTML = `
    <div class="card stat ${ok ? 'ok' : 'err'}">
      <span class="label">Прокси colibri</span>
      <span class="value">${ok ? 'работает' : 'нет связи'}</span>
      <span class="sub">${ok ? esc(proxy.arch || proxy.lms || 'colibri') : esc(proxy.error || '')}</span>
    </div>
    <div class="card stat">
      <span class="label">Модели</span>
      <span class="value">${models.installed || 0}</span>
      <span class="sub">${models.enabled || 0} включено · ${models.disabled || 0} выключено · ${esc(models.size || '')}</span>
    </div>
    <div class="card stat">
      <span class="label">Память</span>
      <span class="value">${system.ram_percent ?? 0}%</span>
      <span class="sub">${fmtBytes(system.ram_used)} из ${fmtBytes(system.ram_total)}</span>
    </div>
    <div class="card stat ${relay.ok ? 'ok' : 'err'}">
      <span class="label">Relay</span>
      <span class="value">${relay.ok ? (online ? 'онлайн' : 'офлайн') : 'ошибка'}</span>
      <span class="sub">${relay.ok ? `${(relay.users || []).length} польз. · ${(relay.shares || []).length} с доступом` : esc(relay.error || '')}</span>
    </div>`;

  const loaded = models.loaded || [];
  const installed = (state.models?.installed) || [];
  const list = loaded.length
    ? loaded.map((name) => `<div class="item"><div><div class="name">${esc(name)}</div><div class="sub">загружена в движок</div></div><span class="pill ok">loaded</span></div>`).join('')
    : installed.slice(0, 4).map((model) => `<div class="item"><div><div class="name">${esc(model.name)}</div><div class="sub">${fmtBytes(model.size)} · ${model.enabled ? 'включена' : 'выключена'}</div></div><span class="pill ${model.loaded ? 'ok' : 'accent'}">${model.loaded ? 'loaded' : 'idle'}</span></div>`).join('');
  $('#overview-models').innerHTML = list || '<div class="empty">Моделей пока нет</div>';

  const device = relay.device || {};
  const relayRows = relay.ok ? `
    <div class="item"><div><div class="name">${esc(device.status || (online ? 'онлайн' : 'офлайн'))}</div><div class="sub">${esc(device.owner ? `владелец: ${device.owner}` : data.relay.device_id || '')}</div></div><span class="pill ${online ? 'ok' : 'err'}">${online ? 'online' : 'offline'}</span></div>
    <div class="item"><div><div class="name">Доступ</div><div class="sub">${esc((relay.shares || []).join(', ') || 'никому не расшарено')}</div></div><span class="pill">${(relay.shares || []).length}</span></div>
    <div class="item"><div><div class="name">Панель</div><div class="sub mono">${esc(data.relay.panel_url || '')}</div></div></div>`
    : `<div class="empty">${esc(relay.error || 'Relay не настроен')}</div>`;
  $('#overview-relay').innerHTML = relayRows;

  const job = data.job;
  const jobCard = $('#overview-job');
  if (job) {
    jobCard.hidden = false;
    $('#overview-job-body').innerHTML = jobMarkup(job);
    if (job.id !== state.jobId && job.status === 'running') startJobPolling(job.id);
  } else {
    jobCard.hidden = true;
  }

  const dot = $('#foot-dot');
  dot.className = `dot ${ok ? 'ok' : 'err'}`;
  $('#foot-status').textContent = ok ? 'прокси отвечает' : 'прокси недоступен';
  $('#updated').textContent = `обновлено ${new Date().toLocaleTimeString('ru-RU')}`;
}

async function loadOverview() {
  try {
    state.overview = await api('/api/overview');
    if (state.overview.build) {
      if (state.build && state.build !== state.overview.build) {
        location.reload();
        return;
      }
      state.build = state.overview.build;
    }
    if (!state.models) {
      state.models = await api('/api/models');
    }
    renderOverview();
  } catch (error) {
    $('#foot-dot').className = 'dot err';
    $('#foot-status').textContent = error.message;
  }
}

// -------------------------------------------------------------------- server

function renderServer() {
  const data = state.server;
  if (!data) return;
  const overview = state.overview || {};
  const system = overview.system || {};
  const services = data.services?.services || [];
  const engine = data.engine || {};
  const gpu = system.gpu || [];

  const gpuCard = gpu.length
    ? `
      <span class="label">GPU</span>
      <span class="value">${gpu[0].utilization}%</span>
      <span class="sub">${esc(gpu[0].name)} · ${gpu[0].temperature}°C</span>`
    : `
      <span class="label">GPU</span>
      <span class="value">—</span>
      <span class="sub">nvidia-smi не найден</span>`;

  $('#server-cards').innerHTML = `
    <div class="card stat">
      <span class="label">CPU</span>
      <span class="value">${system.cpu_percent ?? 0}%</span>
      <span class="sub">${system.cores || '—'} ядер · load ${(system.load || []).join(' / ') || '—'}</span>
    </div>
    <div class="card stat">
      <span class="label">Память</span>
      <span class="value">${system.ram_percent ?? 0}%</span>
      <span class="sub">${fmtBytes(system.ram_used)} из ${fmtBytes(system.ram_total)} · swap ${fmtBytes(system.swap_used)}</span>
    </div>
    <div class="card stat">
      <span class="label">Диск моделей</span>
      <span class="value">${system.disk_percent ?? 0}%</span>
      <span class="sub">свободно ${fmtBytes(system.disk_free)}</span>
    </div>
    <div class="card stat">${gpuCard}</div>`;

  const rows = services.map((service) => {
    const stateLabel = service.state || 'unknown';
    const sub = [service.unit, service.sub, service.pid ? `pid ${service.pid}` : '']
      .filter(Boolean).join(' · ');
    return `
      <div class="item">
        <div>
          <div class="name">${esc(service.label || service.name)}</div>
          <div class="sub mono">${esc(sub)}</div>
          <div class="sub">${esc(service.since || '')}</div>
        </div>
        <span class="pill ${service.active ? 'ok' : 'err'}">${esc(stateLabel)}</span>
        <button class="button small" data-service="${esc(service.name)}">Перезапустить</button>
      </div>`;
  }).join('');
  $('#server-services').innerHTML = rows || '<div class="empty">Службы не найдены</div>';

  const loaded = engine.loaded || [];
  const loadedRows = loaded.length
    ? loaded.map((item) => `
        <div class="item"><div><div class="name">${esc(item.name)}</div>
        <div class="sub">контекст ${item.context || '—'}${item.arch ? ` · ${esc(item.arch)}` : ''}</div></div>
        <span class="pill ok">loaded</span></div>`).join('')
    : '<div class="empty">Модель не загружена</div>';
  const proxy = engine.proxy || {};
  const job = engine.job;
  $('#server-engine').innerHTML = `
    <div class="item"><div><div class="name">Прокси</div>
      <div class="sub mono">${esc(engine.proxy_url || '')}</div>
      <div class="sub">${esc(proxy.error || proxy.arch || proxy.lms || '')}</div></div>
      <span class="pill ${proxy.ok === false ? 'err' : 'ok'}">${proxy.ok === false ? 'offline' : 'online'}</span></div>
    ${loadedRows}
    <div class="item"><div><div class="name">Режим размышления</div>
      <div class="sub">${esc(engine.thinking || 'auto')} · фото ${engine.image_max_dimension || 0} px · токены ${engine.vision_max_tokens || 0}</div></div></div>
    ${job ? `<div class="item"><div><div class="name">Задание</div>
      <div class="sub">${esc(job.kind)} · ${esc(job.status)}</div></div>
      <span class="pill ${job.status === 'running' ? 'accent' : ''}">${esc(job.status)}</span></div>` : ''}`;

  $('#server-gpu').innerHTML = gpu.length
    ? gpu.map((card) => {
        const percent = card.memory_total
          ? Math.round(card.memory_used / card.memory_total * 100)
          : 0;
        return `<div class="item"><div><div class="name">${esc(card.name)}</div>
          <div class="sub">загрузка ${card.utilization}% · VRAM ${fmtBytes(card.memory_used)} из ${fmtBytes(card.memory_total)} (${percent}%) · ${card.temperature}°C</div></div>
          <span class="pill ${card.utilization > 90 ? 'warn' : 'accent'}">GPU ${card.index}</span></div>`;
      }).join('')
    : '<div class="empty">nvidia-smi недоступен. Для NVIDIA установите драйвер; для других GPU метрики не поддерживаются.</div>';
}

async function loadServer() {
  try {
    const [overview, services, engine] = await Promise.all([
      api('/api/overview'),
      api('/api/services'),
      api('/api/engine'),
    ]);
    state.overview = overview;
    state.server = { services, engine };
    renderServer();
  } catch (error) {
    toast(error.message, 'err');
  }
}

// -------------------------------------------------------------------- models

function modelRow(model, speed) {
  const rate = speed?.models?.[model.name];
  const rateText = rate ? rate.average.toFixed(1) : '—';
  const rateSub = rate ? `${rate.count} проверок` : 'нет измерений';
  const chips = [
    `<span class="pill ${model.loaded ? 'ok' : ''}">${model.loaded ? 'loaded' : 'idle'}</span>`,
    `<span class="pill ${model.enabled ? 'accent' : 'err'}">${model.enabled ? 'включена' : 'выключена'}</span>`,
  ].join(' ');
  return `
    <tr data-name="${esc(model.name)}">
      <td><div class="title"><strong>${esc(model.name)}</strong><span>${esc(model.path)}</span></div></td>
      <td>${chips}</td>
      <td>${fmtBytes(model.size)}</td>
      <td>${model.context ? model.context.toLocaleString('ru-RU') : '—'}</td>
      <td><div class="title"><strong>${rateText}</strong><span>${rateSub}</span></div></td>
      <td class="actions">
        ${model.enabled
          ? (model.loaded
            ? `<button class="button small" data-act="unload">Выгрузить</button>`
            : `<button class="button small" data-act="load">Загрузить</button>`)
          : ''}
        <button class="button small ${model.enabled ? '' : 'primary'}" data-act="toggle" data-enabled="${model.enabled ? '0' : '1'}">${model.enabled ? 'Выключить' : 'Включить'}</button>
        <button class="button small danger" data-act="remove">Удалить</button>
      </td>
    </tr>`;
}

function renderModels() {
  const data = state.models;
  if (!data) return;
  const models = data.installed || [];
  $('#models-size').textContent = `${models.length} шт · ${data.total_size_text}`;
  const speed = data.speed || {};
  const average = speed.average;
  const last = speed.last;
  const measured = Object.keys(speed.models || {});
  const loadedCount = models.filter((item) => item.loaded).length;
  $('#speed-cards').innerHTML = `
    <div class="card stat ${average != null ? 'ok' : ''}">
      <span class="label">Средняя по всем моделям</span>
      <span class="value">${average != null ? `${average.toFixed(1)} ток/с` : '—'}</span>
      <span class="sub">${speed.count || 0} замеров · моделей: ${measured.length}</span>
    </div>
    <div class="card stat">
      <span class="label">Последний замер</span>
      <span class="value" style="font-size:18px">${last ? `${last.tok_s.toFixed(1)} ток/с` : '—'}</span>
      <span class="sub">${last ? `${esc(last.model)} · ${last.tokens.toLocaleString('ru-RU')} ток.` : 'нет данных'}</span>
    </div>
    <div class="card stat">
      <span class="label">Модели в статистике</span>
      <span class="value" style="font-size:18px">${measured.length}</span>
      <span class="sub">${loadedCount} загружено · у каждой окно 100</span>
    </div>`;

  $('#models-body').innerHTML = models.length
    ? models.map((model) => modelRow(model, speed)).join('')
    : '<tr><td colspan="6"><div class="empty">Моделей нет. Установите из каталога ниже.</div></td></tr>';

  $$('#models-body tr[data-name]').forEach((row) => {
    const name = row.dataset.name;
    $$('button[data-act]', row).forEach((button) => {
      button.addEventListener('click', () => modelAction(name, button));
    });
  });

  const catalog = data.catalog || [];
  const available = catalog.filter((entry) => entry.fits !== false);
  $('#catalog-note').textContent = `${available.length} доступно этой машине`;
  $('#catalog-body').innerHTML = catalog.map((entry) => {
    const fits = entry.fits !== false;
    const installed = entry.installed;
    const size = entry.download_gb ? `${entry.download_gb} ГБ` : '—';
    const ram = entry.ram_good_gb ? `${entry.ram_good_gb} ГБ` : '—';
    return `
      <tr>
        <td><div class="title"><strong>${esc(entry.name || entry.id)}</strong><span>${esc(entry.summary || entry.repo || '')}</span></div></td>
        <td>${esc(size)}</td>
        <td>${esc(ram)} ${fits ? '' : '<span class="pill warn">не влезет</span>'}</td>
        <td class="actions">${installed
          ? '<span class="pill ok">установлена</span>'
          : `<button class="button small" data-install="${esc(entry.id)}">Установить</button>`}</td>
      </tr>`;
  }).join('') || '<tr><td colspan="4"><div class="empty">Каталог недоступен</div></td></tr>';

  $$('#catalog-body button[data-install]').forEach((button) => {
    button.addEventListener('click', () => installCatalog(button.dataset.install, button));
  });
}

async function loadModels() {
  try {
    state.models = await api('/api/models');
    renderModels();
    if (state.jobId) pollJob();
  } catch (error) {
    toast(error.message, 'err');
  }
}

function modelInfo(name) {
  return (state.models?.installed || []).find((item) => item.name === name) || {};
}

async function modelAction(name, button) {
  const action = button.dataset.act;
  const info = modelInfo(name);
  const busy = Boolean(state.models?.proxy?.scheduler?.active);
  try {
    if (action === 'load') {
      if (busy || info.loaded) {
        if (!confirm(`Загрузить «${name}»? Текущая генерация будет остановлена.`)) return;
      }
      button.disabled = true;
      button.textContent = 'Загружаю…';
      toast(`Загружаю ${name}. Это может занять несколько минут.`);
      await api('/api/models/load', { method: 'POST', body: JSON.stringify({ name }) });
      toast('Модель загружена', 'ok');
      await loadModels();
      return;
    }
    if (action === 'unload') {
      if (busy && !confirm('Выгрузить модель? Текущая генерация будет остановлена.')) return;
      button.disabled = true;
      await api('/api/models/unload', { method: 'POST', body: JSON.stringify({}) });
      toast('Модель выгружена', 'ok');
      await loadModels();
      return;
    }
    if (action === 'toggle') {
      const enabled = button.dataset.enabled === '1';
      const warning = !enabled
        ? (info.loaded
          ? `Выключить «${name}»? Модель загружена, текущая генерация будет остановлена.`
          : `Выключить «${name}» для всех пользователей?`)
        : `Включить «${name}»?`;
      if (!confirm(warning)) return;
      button.disabled = true;
      const result = await api('/api/models/toggle', { method: 'POST', body: JSON.stringify({ name, enabled }) });
      const note = result.applied === false
        ? ' Прокси применит изменение после завершения текущей генерации.'
        : '';
      toast((enabled ? 'Модель включена.' : 'Модель выключена.') + note, 'ok');
      await loadModels();
      return;
    }
    if (action === 'remove') {
      const warning = `Удалить «${name}» с диска? Файлы модели будут удалены.`
        + (info.loaded ? ' Модель загружена, текущая генерация будет остановлена.' : '');
      if (!confirm(warning)) return;
      button.disabled = true;
      const result = await api('/api/models/remove', { method: 'POST', body: JSON.stringify({ name }) });
      const note = result.applied === false
        ? ' Прокси применит изменение после завершения текущей генерации.'
        : '';
      toast('Модель удалена.' + note, 'ok');
      await loadModels();
    }
  } catch (error) {
    toast(error.message, 'err');
    await loadModels();
  }
}

async function installCatalog(id, button) {
  button.disabled = true;
  button.textContent = 'Запускаю…';
  try {
    const result = await api('/api/models/install', {
      method: 'POST',
      body: JSON.stringify({ id }),
    });
    toast('Установка запущена');
    startJobPolling(result.job);
  } catch (error) {
    toast(error.message, 'err');
    button.disabled = false;
    button.textContent = 'Установить';
  }
}

// --------------------------------------------------------------------- jobs

function jobMarkup(job) {
  const status = job.status === 'done' ? 'ok' : job.status === 'failed' ? 'err' : 'warn';
  const label = job.status === 'done' ? 'готово' : job.status === 'failed' ? 'ошибка' : 'выполняется';
  return `<div class="item"><div><div class="name">${esc(job.title)}</div><div class="sub">${fmtDate(job.created)}${job.error ? ` · ${esc(job.error)}` : ''}</div></div><span class="pill ${status}">${label}</span></div>`;
}

function startJobPolling(jobId) {
  state.jobId = jobId;
  state.jobOffset = 0;
  state.jobStatus = 'running';
  state.models = state.models || {};
  const card = $('#job-card');
  card.hidden = false;
  $('#job-title').textContent = 'Задание';
  $('#job-status').textContent = 'выполняется';
  $('#job-status').className = 'pill warn';
  $('#job-log').textContent = '';
  pollJob();
}

async function pollJob() {
  if (!state.jobId) return;
  clearTimeout(state.timers.job);
  try {
    const result = await api(`/api/jobs/${encodeURIComponent(state.jobId)}?offset=${state.jobOffset}`);
    const job = result.job;
    state.jobOffset = job.offset;
    state.jobStatus = job.status;
    const log = $('#job-log');
    if (job.log) {
      log.textContent += job.log;
      log.scrollTop = log.scrollHeight;
    }
    $('#job-title').textContent = job.title;
    const labels = { running: 'выполняется', done: 'готово', failed: 'ошибка' };
    $('#job-status').textContent = labels[job.status] || job.status;
    $('#job-status').className = `pill ${job.status === 'done' ? 'ok' : job.status === 'failed' ? 'err' : 'warn'}`;
    if (job.status === 'running') {
      state.timers.job = setTimeout(pollJob, 1200);
    } else {
      if (job.status === 'done') {
        toast('Задание завершено', 'ok');
      } else {
        toast(job.error || 'Задание завершилось с ошибкой', 'err');
      }
      state.jobId = null;
      await loadModels();
      await loadOverview();
    }
  } catch (error) {
    state.timers.job = setTimeout(pollJob, 2500);
    if (error.message.includes('не найдено')) {
      state.jobId = null;
    }
  }
}

// --------------------------------------------------------------------- relay

function renderRelay() {
  const data = state.relay;
  if (!data) return;
  const device = data.device || {};
  const online = Boolean(device.online);
  const users = data.users || [];
  const shares = new Set((data.shares || []).map((name) => name.toLowerCase()));

  $('#relay-cards').innerHTML = `
    <div class="card stat ${data.ok ? 'ok' : 'err'}">
      <span class="label">Панель</span>
      <span class="value">${data.ok ? 'подключена' : 'ошибка'}</span>
      <span class="sub mono">${esc(data.panel_url || '')}</span>
      ${data.ok ? '' : `<span class="sub">${esc(data.error || '')}</span>`}
    </div>
    <div class="card stat ${online ? 'ok' : 'err'}">
      <span class="label">Устройство</span>
      <span class="value">${online ? 'онлайн' : 'офлайн'}</span>
      <span class="sub">${esc(device.status || data.device_id)}</span>
    </div>
    <div class="card stat">
      <span class="label">Пользователи</span>
      <span class="value">${users.length}</span>
      <span class="sub">${(data.shares || []).length} с доступом к серверу</span>
    </div>
    <div class="card stat">
      <span class="label">Владелец</span>
      <span class="value" style="font-size:16px">${esc(device.owner || '—')}</span>
      <span class="sub">${esc(device.last_seen || '')}</span>
    </div>`;

  $('#relay-users').innerHTML = users.map((user) => `
    <tr data-id="${esc(user.id)}">
      <td><div class="title"><strong>${esc(user.username)}</strong><span>${user.devices} устройств · ${user.tokens} токенов</span></div></td>
      <td><span class="pill ${user.role === 'admin' ? 'accent' : ''}">${esc(user.role)}</span></td>
      <td><span class="pill ${user.disabled ? 'err' : 'ok'}">${user.disabled ? 'выключен' : 'активен'}</span></td>
      <td>${esc(user.last_login || '—')}</td>
      <td class="actions">
        <button class="button small" data-act="password">Пароль</button>
        <button class="button small ${user.disabled ? 'primary' : 'danger'}" data-act="toggle" data-disabled="${user.disabled ? '0' : '1'}">${user.disabled ? 'Включить' : 'Выключить'}</button>
        ${user.username.toLowerCase() === 'admin' || user.username.toLowerCase() === String(device.owner || '').toLowerCase()
          ? ''
          : '<button class="button small danger" data-act="delete">Удалить</button>'}
      </td>
    </tr>`).join('') || '<tr><td colspan="5"><div class="empty">Пользователей нет</div></td></tr>';

  $$('#relay-users tr[data-id]').forEach((row) => {
    const user = users.find((item) => item.id === row.dataset.id);
    $$('button[data-act]', row).forEach((button) => {
      button.addEventListener('click', () => relayUserAction(user, button));
    });
  });

  const owner = String(device.owner || '').toLowerCase();
  const shareCandidates = users.filter((user) => user.username.toLowerCase() !== 'admin');
  $('#relay-shares').innerHTML = shareCandidates.map((user) => {
    const isOwner = user.username.toLowerCase() === owner;
    const checked = isOwner || shares.has(user.username.toLowerCase());
    return `
    <label class="check">
      <input type="checkbox" value="${esc(user.username)}" ${checked ? 'checked' : ''} ${isOwner ? 'disabled' : ''}>
      ${esc(user.username)}${isOwner ? ' <span class="pill accent">владелец</span>' : ''}
    </label>`;
  }).join('') || '<span class="muted">Нет пользователей</span>';

  const local = device.local || {};
  $('#relay-device').innerHTML = `
    <div class="item"><div class="label">ID</div><div class="value mono">${esc(data.device_id || '—')}</div></div>
    <div class="item"><div class="label">Статус</div><div class="value">${esc(device.status || '—')}</div></div>
    <div class="item"><div class="label">Последняя связь</div><div class="value">${esc(device.last_seen || '—')}</div></div>
    <div class="item"><div class="label">LM Studio</div><div class="value mono">${esc(local['LM Studio'] || local.lmstudio || '—')}</div></div>
    <div class="item"><div class="label">E2E-ключ</div><div class="value mono">${esc(device.e2e_key || '—')}</div></div>`;
}

async function loadRelay() {
  const controller = new AbortController();
  const timer = setTimeout(() => controller.abort(), 12000);
  try {
    state.relay = await api('/api/relay', { signal: controller.signal });
    renderRelay();
  } catch (error) {
    // Keep the configured address visible even when the panel is unreachable:
    // the overview already knows it, and an empty state must not look like
    // "the relay address is not set".
    const fallback = state.overview?.relay || {};
    state.relay = {
      ...fallback,
      ok: false,
      error: error.name === 'AbortError'
        ? 'Панель relay не ответила за 12 секунд'
        : error.message,
    };
    renderRelay();
    toast(state.relay.error, 'err');
  } finally {
    clearTimeout(timer);
  }
}

async function relayUserAction(user, button) {
  try {
    if (button.dataset.act === 'password') {
      if (!confirm(`Выпустить новый пароль для «${user.username}»? Старый перестанет работать.`)) return;
      const result = await api('/api/relay/users/password', {
        method: 'POST',
        body: JSON.stringify({ id: user.id }),
      });
      showModal('Новый пароль', `Пользователь ${user.username}. Пароль показывается один раз.`, result.password);
      return;
    }
    if (button.dataset.act === 'toggle') {
      const disabled = button.dataset.disabled === '1';
      if (disabled && !confirm(`Выключить «${user.username}»? Его токены перестанут работать.`)) return;
      await api('/api/relay/users/toggle', {
        method: 'POST',
        body: JSON.stringify({ id: user.id, disabled }),
      });
      toast(disabled ? 'Пользователь выключен' : 'Пользователь включён', 'ok');
      await loadRelay();
      return;
    }
    if (button.dataset.act === 'delete') {
      if (!confirm(`Удалить пользователя «${user.username}»? Его токены и доступы будут удалены безвозвратно.`)) return;
      if (!confirm('Точно удалить? Это действие нельзя отменить.')) return;
      await api('/api/relay/users/delete', {
        method: 'POST',
        body: JSON.stringify({ id: user.id }),
      });
      toast(`Пользователь ${user.username} удалён`, 'ok');
      await loadRelay();
    }
  } catch (error) {
    toast(error.message, 'err');
  }
}

// ---------------------------------------------------------------------- logs

async function loadLogs() {
  const name = $('#log-select').value;
  $('#log-download').href = `/api/logs/download?name=${encodeURIComponent(name)}`;
  try {
    const result = await api(`/api/logs?name=${encodeURIComponent(name)}&lines=400`);
    $('#log-body').textContent = result.lines || result.error || 'Пусто';
    $('#log-body').scrollTop = $('#log-body').scrollHeight;
  } catch (error) {
    $('#log-body').textContent = error.message;
  }
}

// ------------------------------------------------------------------ settings

async function loadSettings() {
  try {
    const result = await api('/api/config');
    const config = result.config;
    $('#settings-path').textContent = config.config_path;
    $('#settings-kv').innerHTML = `
      <div class="item"><div class="label">Конфиг</div><div class="value mono">${esc(config.config_path)}</div></div>
      <div class="item"><div class="label">Модели</div><div class="value mono">${esc(config.models_dir)}</div></div>
      <div class="item"><div class="label">Бинарь colibri</div><div class="value mono">${esc(config.coli_bin)}</div></div>
      <div class="item"><div class="label">Прокси</div><div class="value mono">${esc(config.proxy_url)}</div></div>
      <div class="item"><div class="label">Служба прокси</div><div class="value mono">${esc(config.proxy_service)}</div></div>
      <div class="item"><div class="label">Служба панели</div><div class="value mono">${esc(config.control_service || '—')}</div></div>
      <div class="item"><div class="label">Служба relay</div><div class="value mono">${esc(config.relay_agent_service || '—')}</div></div>
      <div class="item"><div class="label">Панель relay</div><div class="value mono">${esc(config.relay_panel)}</div></div>
      <div class="item"><div class="label">Устройство relay</div><div class="value mono">${esc(config.relay_device)}</div></div>
      <div class="item"><div class="label">Пароль relay</div><div class="value">${config.has_relay_password ? 'сохранён' : 'не задан'}</div></div>`;
    $('#image-max-dimension').value = String(config.image_max_dimension ?? 512);
    $('#vision-max-tokens').value = String(config.vision_max_tokens ?? 0);
    $('#thinking-mode').value = String(config.thinking || 'auto');
  } catch (error) {
    toast(error.message, 'err');
  }
}

// ------------------------------------------------------------------- actions

$('#refresh').addEventListener('click', () => location.reload());
$('#models-refresh').addEventListener('click', () => loadModels());
$('#relay-refresh').addEventListener('click', () => loadRelay());
$('#log-refresh').addEventListener('click', () => loadLogs());
$('#log-select').addEventListener('change', () => loadLogs());
$('#server-refresh').addEventListener('click', () => loadServer());
$('#server-services').addEventListener('click', async (event) => {
  const button = event.target.closest('[data-service]');
  if (!button) return;
  const name = button.dataset.service;
  const label = button.closest('.item')?.querySelector('.name')?.textContent || name;
  if (!confirm(`Перезапустить «${label}»? Текущая работа службы прервётся.`)) return;
  button.disabled = true;
  try {
    await api('/api/services/restart', {
      method: 'POST',
      body: JSON.stringify({ name }),
    });
    toast(`${label}: перезапущено`, 'ok');
    setTimeout(loadServer, 2000);
  } catch (error) {
    toast(error.message, 'err');
  } finally {
    button.disabled = false;
  }
});
$('#config-backup').addEventListener('click', async () => {
  try {
    const result = await api('/api/config/backup');
    const blob = new Blob([JSON.stringify(result.config, null, 2) + '\n'], {
      type: 'application/json',
    });
    const link = document.createElement('a');
    const stamp = new Date().toISOString().slice(0, 19).replaceAll(':', '-');
    link.href = URL.createObjectURL(blob);
    link.download = `colibri-control-config-${stamp}.json`;
    document.body.appendChild(link);
    link.click();
    link.remove();
    URL.revokeObjectURL(link.href);
    toast('Конфиг скачан', 'ok');
  } catch (error) {
    toast(error.message, 'err');
  }
});
$('#config-restore').addEventListener('change', async (event) => {
  const file = event.target.files?.[0];
  event.target.value = '';
  if (!file) return;
  try {
    const parsed = JSON.parse(await file.text());
    const config = parsed.config || parsed;
    if (!confirm('Заменить текущий конфиг панели? Пароли и пути будут перезаписаны.')) return;
    await api('/api/config/restore', {
      method: 'POST',
      body: JSON.stringify({ config }),
    });
    toast('Конфиг восстановлен. Проверьте службы', 'ok');
    await loadServer();
  } catch (error) {
    toast(error.message, 'err');
  }
});

$('#quick-restart').addEventListener('click', restartProxy);
$('#settings-restart').addEventListener('click', restartProxy);
$('#quick-refresh-models').addEventListener('click', async () => {
  try {
    await api('/api/models/refresh', { method: 'POST', body: '{}' });
    await loadModels();
    toast('Каталог перечитан', 'ok');
  } catch (error) { toast(error.message, 'err'); }
});
$('#quick-relay').addEventListener('click', () => {
  const url = state.relay?.panel_url || state.overview?.relay?.panel_url;
  if (url) window.open(url, '_blank', 'noopener');
  else toast('Адрес панели не задан', 'err');
});
$('#quick-chat').addEventListener('click', () => {
  const url = state.overview?.proxy_url || 'http://127.0.0.1:8000';
  window.open(url.replace(/\/$/, '') + '/health', '_blank', 'noopener');
});
$('#settings-save-images').addEventListener('click', async () => {
  try {
    await api('/api/config/images', {
      method: 'POST',
      body: JSON.stringify({
        image_max_dimension: Number($('#image-max-dimension').value || 0),
        vision_max_tokens: Number($('#vision-max-tokens').value || 0),
        thinking: $('#thinking-mode').value || 'auto',
      }),
    });
    toast('Сохранено. Перезапустите прокси', 'ok');
  } catch (error) { toast(error.message, 'err'); }
});
$('#settings-config').addEventListener('click', async () => {
  try {
    await api('/api/open', { method: 'POST', body: JSON.stringify({ target: 'config' }) });
  } catch (error) { toast(error.message, 'err'); }
});

async function restartProxy() {
  if (!confirm('Перезапустить прокси colibri? Текущие ответы и задания будут прерваны.')) return;
  try {
    await api('/api/proxy/restart', { method: 'POST', body: '{}' });
    toast('Прокси перезапускается', 'ok');
    setTimeout(loadOverview, 2500);
  } catch (error) {
    toast(error.message, 'err');
  }
}

$('#shares-save').addEventListener('click', async () => {
  const users = $$('#relay-shares input:checked:not(:disabled)').map((input) => input.value);
  try {
    await api('/api/relay/shares', {
      method: 'POST',
      body: JSON.stringify({ users }),
    });
    toast('Доступ обновлён', 'ok');
    await loadRelay();
  } catch (error) {
    toast(error.message, 'err');
  }
});

$('#form-user').addEventListener('submit', async (event) => {
  event.preventDefault();
  const form = event.currentTarget;
  const data = new FormData(form);
  const button = $('button[type="submit"]', form);
  button.disabled = true;
  try {
    const result = await api('/api/relay/users/create', {
      method: 'POST',
      body: JSON.stringify({
        username: data.get('username'),
        password: data.get('password'),
        role: data.get('role'),
        share: data.get('share') === 'on',
      }),
    });
    form.reset();
    if (result.password) {
      showModal('Пользователь создан', `Логин: ${result.user.username}. Пароль показывается один раз.`, result.password);
    } else {
      toast(`Пользователь ${result.user.username} создан`, 'ok');
    }
    await loadRelay();
  } catch (error) {
    toast(error.message, 'err');
  } finally {
    button.disabled = false;
  }
});

$('#form-url').addEventListener('submit', async (event) => {
  event.preventDefault();
  const data = new FormData(event.currentTarget);
  try {
    const result = await api('/api/models/install', {
      method: 'POST',
      body: JSON.stringify({ name: data.get('name'), url: data.get('url') }),
    });
    event.currentTarget.reset();
    toast('Загрузка запущена');
    startJobPolling(result.job);
  } catch (error) { toast(error.message, 'err'); }
});

$('#form-path').addEventListener('submit', async (event) => {
  event.preventDefault();
  const data = new FormData(event.currentTarget);
  try {
    const result = await api('/api/models/install', {
      method: 'POST',
      body: JSON.stringify({ name: data.get('name'), path: data.get('path') }),
    });
    event.currentTarget.reset();
    toast('Импорт запущен');
    startJobPolling(result.job);
  } catch (error) { toast(error.message, 'err'); }
});

// --------------------------------------------------------------- boot + poll

document.addEventListener('visibilitychange', () => {
  if (document.hidden) return;
  if (state.view === 'overview') loadOverview();
  if (state.view === 'server') loadServer();
});

setInterval(() => {
  if (document.hidden) return;
  if (state.view === 'overview') loadOverview();
}, 6000);
setInterval(() => {
  if (document.hidden || state.view !== 'server') return;
  loadServer();
}, 8000);
setInterval(() => {
  if (document.hidden || state.view !== 'models') return;
  if (!state.jobId) loadModels();
}, 12000);
setInterval(() => {
  if (document.hidden || state.view !== 'relay') return;
  loadRelay();
}, 30000);
setInterval(() => {
  if (document.hidden || state.view !== 'logs') return;
  loadLogs();
}, 8000);

loadOverview().then(async () => {
  try {
    state.models = state.models || await api('/api/models');
    renderModels();
    if (state.overview?.job?.id && state.overview.job.status === 'running') {
      startJobPolling(state.overview.job.id);
    }
  } catch {
    // Models are loaded when the tab opens.
  }
});
