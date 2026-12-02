(function () {
  'use strict';

  var TOKEN = new URLSearchParams(location.search).get('t') || '';
  var STORAGE_LANG = 'maxsunlight.lang';
  var state = null;
  var busy = false;
  var toastTimer = null;

  var I18N = {
    zh: {
      tagline: '铭瑄主板灯效控制 · 直连模式',
      quit: '退出程序',
      service: '服务',
      port: '控制端口',
      rights: '权限',
      autoStart: '开机自启',
      dataPath: '配置目录',
      apply: '应用并保存',
      scan: '扫描设备',
      refresh: '刷新状态',
      stopAfter: '应用后停止服务（CPU 0%）',
      stopService: '停止服务',
      startService: '启动服务',
      devices: '灯效设备',
      hint: '取消勾选 = 关闭该设备的灯',
      empty: '还没有设备数据。先点「扫描设备」读取主板和内存的灯珠。',
      log: '运行日志',
      footer: '与铭瑄 MaxsunSync 服务通信，不启动图形主程序。仅在本机 127.0.0.1 上监听。',
      admin: '管理员',
      user: '普通权限',
      running: '运行中',
      stopped: '已停止',
      notFound: '未安装',
      portOpen: '开放',
      portClosed: '关闭',
      autoOn: '已注册',
      autoOff: '未注册',
      applying: '应用中…',
      scanning: '扫描中…',
      applied: '已应用 {n} 个设备',
      appliedStopped: '已应用 {n} 个设备，服务已停止（CPU 0%）',
      appliedPending: '已应用 {n} 个设备，但服务未能停止',
      scanned: '扫描完成，共 {n} 个设备',
      saved: '已保存',
      errElevated: '管理员权限才能执行此操作，请用 MaxsunLight.cmd 启动。',
      notElevatedNotice: '当前不是管理员：可以点灯和改配置，但启动/停止服务、注册开机自启需要管理员权限。用 MaxsunLight.cmd 启动即可提权。',
      serviceStoppedNotice: '服务已停止。点「启动服务」（需管理员）后再点灯；或直接点「应用并保存」，程序会尝试启动服务。',
      quitConfirm: '确定要退出 MaxsunLight 吗？灯效会保持在最后一帧。',
      quitDone: '程序已退出，现在可以关闭这个页面。',
      logEmpty: '暂无日志。',
      failed: '操作失败'
    },
    en: {
      tagline: 'MAXSUN motherboard lighting · direct mode',
      quit: 'Quit',
      service: 'Service',
      port: 'Control port',
      rights: 'Rights',
      autoStart: 'Start at boot',
      dataPath: 'Data folder',
      apply: 'Apply & save',
      scan: 'Scan devices',
      refresh: 'Refresh',
      stopAfter: 'Stop service after apply (0% CPU)',
      stopService: 'Stop service',
      startService: 'Start service',
      devices: 'LED devices',
      hint: 'Uncheck = turn that device off',
      empty: 'No devices yet. Click "Scan devices" to read the motherboard and memory LEDs.',
      log: 'Log',
      footer: 'Talks to the MAXSUN Sync service directly, without the GUI. Listens on 127.0.0.1 only.',
      admin: 'Administrator',
      user: 'Standard user',
      running: 'Running',
      stopped: 'Stopped',
      notFound: 'Not installed',
      portOpen: 'open',
      portClosed: 'closed',
      autoOn: 'registered',
      autoOff: 'not registered',
      applying: 'Applying…',
      scanning: 'Scanning…',
      applied: 'Applied to {n} device(s)',
      appliedStopped: 'Applied to {n} device(s); service stopped (0% CPU)',
      appliedPending: 'Applied to {n} device(s), but the service could not be stopped',
      scanned: 'Scan finished: {n} device(s)',
      saved: 'Saved',
      errElevated: 'Administrator rights are required. Start with MaxsunLight.cmd.',
      notElevatedNotice: 'Not elevated: lighting and settings work, but starting/stopping the service and the boot task need administrator rights. Use MaxsunLight.cmd to elevate.',
      serviceStoppedNotice: 'The service is stopped. Start it (admin) before applying, or just click "Apply & save" and the app will try to start it.',
      quitConfirm: 'Quit MaxsunLight? The LEDs keep the last frame.',
      quitDone: 'The app has exited. You can close this page.',
      logEmpty: 'No log entries yet.',
      failed: 'Failed'
    }
  };

  var lang = localStorage.getItem(STORAGE_LANG);
  if (lang !== 'zh' && lang !== 'en') {
    lang = (navigator.language || 'en').toLowerCase().indexOf('zh') === 0 ? 'zh' : 'en';
  }

  function t(key) {
    var table = I18N[lang] || I18N.en;
    return table[key] || key;
  }

  function format(template, values) {
    return template.replace(/\{(\w+)\}/g, function (match, name) {
      return values && values[name] !== undefined ? values[name] : match;
    });
  }

  function $(id) { return document.getElementById(id); }

  function applyLanguage() {
    document.documentElement.lang = lang === 'zh' ? 'zh-CN' : 'en';
    var nodes = document.querySelectorAll('[data-i18n]');
    for (var i = 0; i < nodes.length; i++) {
      var key = nodes[i].getAttribute('data-i18n');
      if (key && I18N[lang][key]) { nodes[i].textContent = I18N[lang][key]; }
    }
    $('langBtn').textContent = lang === 'zh' ? 'EN' : '中文';
    localStorage.setItem(STORAGE_LANG, lang);
  }

  function toast(message, kind) {
    var box = $('toast');
    box.textContent = message;
    box.className = 'toast ' + (kind || '');
    if (toastTimer) { clearTimeout(toastTimer); }
    toastTimer = setTimeout(function () { box.className = 'toast hidden'; }, 4200);
  }

  function showNotice(message, isError) {
    var box = $('notice');
    if (!message) { box.className = 'notice hidden'; box.textContent = ''; return; }
    box.textContent = message;
    box.className = 'notice' + (isError ? ' error' : '');
  }

  function api(path, options) {
    options = options || {};
    var init = {
      method: options.method || 'GET',
      headers: { 'X-Maxsun-Token': TOKEN },
      cache: 'no-store'
    };
    if (options.body !== undefined) {
      init.headers['Content-Type'] = 'application/json';
      init.body = JSON.stringify(options.body);
    }
    return fetch(path, init).then(function (response) {
      return response.json().catch(function () { return {}; }).then(function (data) {
        if (!response.ok || data.ok === false) {
          throw new Error(data.error || ('HTTP ' + response.status));
        }
        return data;
      });
    });
  }

  function rgbToHex(rgb) {
    var parts = String(rgb).split(',').map(function (part) { return parseInt(part, 10); });
    if (parts.length < 3 || parts.some(isNaN)) { return '#a439f5'; }
    function hex(value) { return Math.max(0, Math.min(255, value)).toString(16).padStart(2, '0'); }
    return '#' + hex(parts[0]) + hex(parts[1]) + hex(parts[2]);
  }

  function hexToRgb(hex) {
    var match = /^#?([0-9a-f]{6})$/i.exec(String(hex).trim());
    if (!match) { return null; }
    var value = parseInt(match[1], 16);
    return [(value >> 16) & 255, (value >> 8) & 255, value & 255].join(', ');
  }

  function makeCard(device) {
    var card = document.createElement('article');
    card.className = 'card' + (device.Enabled ? '' : ' off');
    card.dataset.guid = device.Guid;
    card.dataset.index = String(device.Index);

    var head = document.createElement('div');
    head.className = 'card-head';

    var toggle = document.createElement('label');
    toggle.className = 'switch small';
    var checkbox = document.createElement('input');
    checkbox.type = 'checkbox';
    checkbox.className = 'dev-enabled';
    checkbox.checked = !!device.Enabled;
    checkbox.addEventListener('change', function () {
      card.classList.toggle('off', !checkbox.checked);
    });
    var track = document.createElement('span');
    track.className = 'track';
    var thumb = document.createElement('span');
    thumb.className = 'thumb';
    track.appendChild(thumb);
    toggle.appendChild(checkbox);
    toggle.appendChild(track);

    var title = document.createElement('div');
    title.className = 'card-title';
    var name = document.createElement('strong');
    name.textContent = device.Name || ('Device ' + device.Index);
    name.title = device.Name || '';
    var meta = document.createElement('span');
    meta.textContent = device.LedCount + ' LEDs · index ' + device.Index;
    title.appendChild(name);
    title.appendChild(meta);

    head.appendChild(toggle);
    head.appendChild(title);

    var body = document.createElement('div');
    body.className = 'card-body';

    var colorLine = document.createElement('div');
    colorLine.className = 'color-line';
    var colorInput = document.createElement('input');
    colorInput.type = 'color';
    colorInput.className = 'dev-color';
    colorInput.value = rgbToHex(device.Rgb);
    var rgbInput = document.createElement('input');
    rgbInput.type = 'text';
    rgbInput.className = 'dev-rgb';
    rgbInput.value = device.Rgb;
    rgbInput.spellcheck = false;
    rgbInput.setAttribute('aria-label', 'RGB');
    colorInput.addEventListener('input', function () {
      var rgb = hexToRgb(colorInput.value);
      if (rgb) { rgbInput.value = rgb; }
    });
    rgbInput.addEventListener('change', function () {
      var rgb = hexToRgb('#' + rgbInput.value.split(',').map(function (part) {
        var value = parseInt(part, 10);
        return isNaN(value) ? '00' : Math.max(0, Math.min(255, value)).toString(16).padStart(2, '0');
      }).join(''));
      if (rgb) { colorInput.value = rgbToHex(rgb); }
    });
    colorLine.appendChild(colorInput);
    colorLine.appendChild(rgbInput);

    var brightLine = document.createElement('div');
    brightLine.className = 'bright-line';
    var slider = document.createElement('input');
    slider.type = 'range';
    slider.min = '0';
    slider.max = '100';
    slider.className = 'dev-bright';
    slider.value = String(device.Brightness);
    var number = document.createElement('input');
    number.type = 'number';
    number.min = '0';
    number.max = '100';
    number.className = 'dev-bright-num';
    number.value = String(device.Brightness);
    var suffix = document.createElement('span');
    suffix.className = 'suffix';
    suffix.textContent = '%';
    slider.addEventListener('input', function () { number.value = slider.value; });
    number.addEventListener('input', function () {
      var value = parseInt(number.value, 10);
      if (!isNaN(value)) { slider.value = String(Math.max(0, Math.min(100, value))); }
    });
    brightLine.appendChild(slider);
    brightLine.appendChild(number);
    brightLine.appendChild(suffix);

    body.appendChild(colorLine);
    body.appendChild(brightLine);
    card.appendChild(head);
    card.appendChild(body);
    return card;
  }

  function renderDevices(devices) {
    var grid = $('deviceGrid');
    grid.innerHTML = '';
    devices.forEach(function (device) { grid.appendChild(makeCard(device)); });
    $('deviceCount').textContent = String(devices.length);
    $('emptyState').className = devices.length === 0 ? 'empty' : 'empty hidden';
    grid.className = devices.length === 0 ? 'grid hidden' : 'grid';
  }

  function render() {
    if (!state) { return; }
    var service = state.service || {};
    var running = service.Status === 'Running';
    var portOpen = !!service.PortOpen;

    var dot = $('serviceDot');
    dot.className = 'dot ' + (running ? (portOpen ? 'ok' : 'warn') : 'err');
    $('serviceText').textContent = running ? t('running') : (service.Status === 'NotFound' ? t('notFound') : t('stopped'));
    $('portText').textContent = (service.PortOpen ? t('portOpen') : t('portClosed'));
    $('elevText').textContent = state.elevated ? t('admin') : t('user');
    $('dataPath').textContent = state.paths && state.paths.data ? state.paths.data : '';
    $('dataPath').title = $('dataPath').textContent;
    $('version').textContent = state.version || '';

    var auto = state.autoStart || {};
    $('autoStartToggle').checked = !!auto.Registered;

    var stopAfter = state.settings ? !!state.settings.stopServiceAfterApply : true;
    $('stopAfterToggle').checked = stopAfter;

    var serviceBtn = $('serviceBtn');
    serviceBtn.textContent = running ? t('stopService') : t('startService');
    serviceBtn.disabled = busy;

    renderDevices(state.devices || []);

    if (!state.elevated) {
      showNotice(t('notElevatedNotice'));
    } else if (!running) {
      showNotice(t('serviceStoppedNotice'));
    } else {
      showNotice('');
    }
  }

  function collectDevices() {
    var cards = document.querySelectorAll('.card');
    var result = [];
    for (var i = 0; i < cards.length; i++) {
      var card = cards[i];
      var brightness = parseInt(card.querySelector('.dev-bright-num').value, 10);
      result.push({
        guid: card.dataset.guid,
        index: parseInt(card.dataset.index, 10),
        enabled: card.querySelector('.dev-enabled').checked,
        rgb: card.querySelector('.dev-rgb').value,
        brightness: isNaN(brightness) ? 100 : Math.max(0, Math.min(100, brightness))
      });
    }
    return result;
  }

  function refresh() {
    return api('/api/state').then(function (data) {
      state = data.state;
      render();
      return loadLog();
    }).catch(function (error) {
      showNotice(t('failed') + ': ' + error.message, true);
    });
  }

  function loadLog() {
    return api('/api/log?tail=150').then(function (data) {
      var lines = data.lines || [];
      $('log').textContent = lines.length ? lines.join('\n') : t('logEmpty');
      $('logMeta').textContent = lines.length ? '(' + lines.length + ')' : '';
    }).catch(function () { });
  }

  function setBusy(value, button) {
    busy = value;
    var buttons = document.querySelectorAll('button');
    for (var i = 0; i < buttons.length; i++) { buttons[i].disabled = value; }
    if (button) { button.textContent = value ? t('applying') : button.dataset.label; }
    if (!value) { render(); }
  }

  function runApply() {
    if (busy) { return; }
    var devices = collectDevices();
    var stopAfter = $('stopAfterToggle').checked;
    var applyBtn = $('applyBtn');
    applyBtn.dataset.label = t('apply');
    setBusy(true, applyBtn);
    api('/api/apply', {
      method: 'POST',
      body: {
        devices: devices,
        keepService: !stopAfter,
        stopServiceAfterApply: stopAfter
      }
    }).then(function (result) {
      var count = result.applied || 0;
      if (result.stopped) { toast(format(t('appliedStopped'), { n: count }), 'ok'); }
      else if (stopAfter) { toast(format(t('appliedPending'), { n: count }), ''); }
      else { toast(format(t('applied'), { n: count }), 'ok'); }
      if (result.errors && result.errors.length) {
        showNotice(result.errors.join(' · '), true);
      }
    }).catch(function (error) {
      showNotice(t('failed') + ': ' + error.message, true);
    }).then(function () {
      setBusy(false, applyBtn);
      refresh();
    });
  }

  function runScan() {
    if (busy) { return; }
    var scanBtn = $('scanBtn');
    scanBtn.dataset.label = t('scan');
    setBusy(true, scanBtn);
    scanBtn.textContent = t('scanning');
    api('/api/scan', { method: 'POST', body: { stopAfter: false } }).then(function (result) {
      toast(format(t('scanned'), { n: (result.devices || []).length }), 'ok');
    }).catch(function (error) {
      showNotice(t('failed') + ': ' + error.message, true);
    }).then(function () {
      setBusy(false, scanBtn);
      refresh();
    });
  }

  function runServiceToggle() {
    if (busy) { return; }
    var running = state && state.service && state.service.Status === 'Running';
    var serviceBtn = $('serviceBtn');
    setBusy(true, serviceBtn);
    api('/api/service', { method: 'POST', body: { action: running ? 'stop' : 'start' } }).then(function () {
      toast(running ? t('stopped') : t('running'), 'ok');
    }).catch(function (error) {
      showNotice(t('failed') + ': ' + error.message, true);
    }).then(function () {
      setBusy(false, serviceBtn);
      refresh();
    });
  }

  function runAutoStartToggle() {
    var toggle = $('autoStartToggle');
    var enabled = toggle.checked;
    api('/api/autostart', { method: 'POST', body: { enabled: enabled } }).then(function () {
      toast(enabled ? t('autoOn') : t('autoOff'), 'ok');
    }).catch(function (error) {
      toggle.checked = !enabled;
      showNotice(t('failed') + ': ' + error.message + (state && !state.elevated ? ' — ' + t('errElevated') : ''), true);
    });
  }

  function runQuit() {
    if (!confirm(t('quitConfirm'))) { return; }
    api('/api/quit', { method: 'POST', body: {} }).then(function () {
      setBusy(true);
      showNotice(t('quitDone'));
      toast(t('quitDone'), 'ok');
    }).catch(function () {
      showNotice(t('quitDone'));
    });
  }

  function init() {
    applyLanguage();
    $('langBtn').addEventListener('click', function () {
      lang = lang === 'zh' ? 'en' : 'zh';
      applyLanguage();
      render();
      loadLog();
    });
    $('applyBtn').addEventListener('click', runApply);
    $('scanBtn').addEventListener('click', runScan);
    $('emptyScanBtn').addEventListener('click', runScan);
    $('refreshBtn').addEventListener('click', function () { refresh(); });
    $('serviceBtn').addEventListener('click', runServiceToggle);
    $('quitBtn').addEventListener('click', runQuit);
    $('autoStartToggle').addEventListener('change', runAutoStartToggle);
    $('stopAfterToggle').addEventListener('change', function () {
      if (!state || busy) { return; }
      api('/api/settings', {
        method: 'POST',
        body: {
          devices: collectDevices(),
          stopServiceAfterApply: $('stopAfterToggle').checked
        }
      }).then(function () { toast(t('saved'), 'ok'); })
        .catch(function (error) { showNotice(t('failed') + ': ' + error.message, true); });
    });
    document.addEventListener('keydown', function (event) {
      if (event.key === 'Escape') { $('notice').className = 'notice hidden'; }
    });
    refresh();
  }

  init();
})();
