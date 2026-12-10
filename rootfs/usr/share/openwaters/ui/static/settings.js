(function () {
  "use strict";

  var POLL_MS = 10000;
  var REQUEST_TIMEOUT_MS = 5000;
  var MAX_OUTPUTS = 8;

  var STATUS_POLL_MS = 10000;
  var RESET_POLL_MS = 2000;
  var shared = window.OpenWaters;

  var $ = function (id) { return document.getElementById(id); };
  // True once the host changes a field, so a poll never overwrites what they are typing.
  var dirty = false;
  // What was last saved, until the device's settings file shows it or reports on the change.
  var pending = null;
  var pendingSince = null;
  var lastData = null;
  var lastStatus = null;
  var outputSeq = 0;
  var timers = [];
  var resetting = false;

  function el(tag, text, cls) {
    var node = document.createElement(tag);
    if (text != null) node.textContent = text;
    if (cls) node.className = cls;
    return node;
  }

  function get(obj, path) {
    var cur = obj;
    for (var i = 0; i < path.length; i++) {
      if (cur == null || typeof cur !== "object") return null;
      cur = cur[path[i]];
    }
    return cur === undefined ? null : cur;
  }

  // The settings file may be missing, partial or from a different version, so every part falls back to its default.
  function normalize(s) {
    var r = get(s, ["receiver"]) || {};
    var outputs = get(s, ["outputs"]);
    return {
      name: typeof get(s, ["name"]) === "string" ? s.name : "",
      wifi_country: typeof get(s, ["wifi_country"]) === "string" ? s.wifi_country : "",
      receiver: {
        gain: r.gain === "auto" || typeof r.gain === "number" ? r.gain : null,
        ppm: typeof r.ppm === "number" ? r.ppm : null,
        bias_tee: r.bias_tee === true,
        config: r.config && typeof r.config === "object" ? r.config : null
      },
      outputs: Array.isArray(outputs) ? outputs.filter(function (o) { return o && typeof o === "object"; }).map(function (o) {
        return { type: o.type === "tcp" ? "tcp" : "udp", host: typeof o.host === "string" ? o.host : "", port: typeof o.port === "number" ? o.port : "" };
      }) : []
    };
  }

  // ---- Form ----

  function showGainValue() {
    $("gain-value-field").hidden = $("gain-mode").value !== "set";
  }

  function addOutput(o) {
    var n = ++outputSeq;
    var li = el("li", null, "output");
    var fs = el("fieldset");
    fs.appendChild(el("legend", "Destination"));

    var typeField = el("div", null, "field");
    var typeLabel = el("label", "Protocol");
    typeLabel.htmlFor = "out-type-" + n;
    var type = el("select");
    type.id = "out-type-" + n;
    type.className = "out-type";
    [["udp", "UDP"], ["tcp", "TCP"]].forEach(function (t) {
      var opt = el("option", t[1]);
      opt.value = t[0];
      type.appendChild(opt);
    });
    type.value = o.type;
    typeField.appendChild(typeLabel);
    typeField.appendChild(type);

    var hostField = el("div", null, "field");
    var hostLabel = el("label", "Host name or address");
    hostLabel.htmlFor = "out-host-" + n;
    var host = el("input");
    host.type = "text";
    host.id = "out-host-" + n;
    host.className = "out-host";
    host.maxLength = 253;
    host.autocapitalize = "none";
    host.setAttribute("autocorrect", "off");
    host.spellcheck = false;
    host.value = o.host;
    hostField.appendChild(hostLabel);
    hostField.appendChild(host);

    var portField = el("div", null, "field");
    var portLabel = el("label", "Port");
    portLabel.htmlFor = "out-port-" + n;
    var port = el("input");
    port.type = "number";
    port.id = "out-port-" + n;
    port.className = "out-port";
    port.min = "1";
    port.max = "65535";
    port.step = "1";
    port.inputMode = "numeric";
    port.value = o.port === "" || o.port == null ? "" : String(o.port);
    portField.appendChild(portLabel);
    portField.appendChild(port);

    var remove = el("button", "Remove");
    remove.type = "button";
    remove.className = "out-remove";
    remove.addEventListener("click", function () {
      li.remove();
      dirty = true;
      updateAddButton();
      $("add-output").focus();
    });

    fs.appendChild(typeField);
    fs.appendChild(hostField);
    fs.appendChild(portField);
    fs.appendChild(remove);
    li.appendChild(fs);
    $("outputs").appendChild(li);
    updateAddButton();
    return host;
  }

  // Destinations are numbered in order, so the numbers match the ones in error messages and each Remove button says which one it removes.
  function updateAddButton() {
    var rows = $("outputs").children;
    for (var i = 0; i < rows.length; i++) {
      rows[i].querySelector("legend").textContent = "Destination " + (i + 1);
      rows[i].querySelector(".out-remove").setAttribute("aria-label", "Remove destination " + (i + 1));
    }
    var full = rows.length >= MAX_OUTPUTS;
    $("add-output").disabled = full;
    $("add-output").textContent = full ? "At most " + MAX_OUTPUTS + " destinations" : "Add a destination";
  }

  function fillForm(s) {
    $("name").value = s.name;
    var gain = s.receiver.gain;
    $("gain-mode").value = gain === "auto" ? "auto" : typeof gain === "number" ? "set" : "default";
    $("gain-value").value = typeof gain === "number" ? String(gain) : "";
    showGainValue();
    $("ppm").value = s.receiver.ppm == null ? "" : String(s.receiver.ppm);
    $("bias-tee").checked = s.receiver.bias_tee;
    $("config").value = s.receiver.config == null ? "" : JSON.stringify(s.receiver.config, null, 2);
    if (s.receiver.config != null) $("advanced").open = true;
    $("outputs").textContent = "";
    s.outputs.forEach(addOutput);
    updateAddButton();
  }

  // Returns the settings object to send, or throws an Error whose message tells the host what to fix and whose field names the input to focus.
  function readForm() {
    function fail(message, field) {
      var e = new Error(message);
      e.field = field;
      throw e;
    }
    var name = $("name").value.trim();
    if (name.length > 64) fail("The station name can be at most 64 characters.", $("name"));

    var gain = null;
    var mode = $("gain-mode").value;
    if (mode === "auto") gain = "auto";
    else if (mode === "set") {
      var g = $("gain-value").value.trim();
      gain = Number(g);
      if (g === "" || !isFinite(gain) || gain < 0 || gain > 50) fail("Enter a gain from 0 to 50 dB, or choose Default or Automatic.", $("gain-value"));
    }

    var ppm = null;
    var p = $("ppm").value.trim();
    if ($("ppm").validity && $("ppm").validity.badInput) fail("The frequency correction must be a whole number from -200 to 200, or empty.", $("ppm"));
    if (p !== "") {
      ppm = Number(p);
      if (!/^-?\d+$/.test(p) || ppm < -200 || ppm > 200) fail("The frequency correction must be a whole number from -200 to 200, or empty.", $("ppm"));
    }

    var config = null;
    var c = $("config").value.trim();
    if (c !== "") {
      try { config = JSON.parse(c); } catch (e) { config = undefined; }
      if (!config || typeof config !== "object") {
        $("advanced").open = true;
        fail("The advanced receiver configuration must be a JSON object or list, or empty.", $("config"));
      }
    }

    var outputs = [];
    var rows = $("outputs").children;
    for (var i = 0; i < rows.length; i++) {
      var host = rows[i].querySelector(".out-host");
      var portEl = rows[i].querySelector(".out-port");
      var h = host.value.trim();
      var portText = portEl.value.trim();
      var port = Number(portText);
      if (!h) fail("Enter a host name or address for destination " + (i + 1) + ", or remove it.", host);
      if (!/^\d+$/.test(portText) || port < 1 || port > 65535) fail("Enter a port from 1 to 65535 for destination " + (i + 1) + ".", portEl);
      outputs.push({ type: rows[i].querySelector(".out-type").value, host: h, port: port });
    }

    return {
      name: name,
      // The country is saved by itself from the Wi-Fi section; an empty one here would clear it.
      wifi_country: savedCountry,
      receiver: { gain: gain, ppm: ppm, bias_tee: $("bias-tee").checked, config: config },
      outputs: outputs
    };
  }

  // ---- Device state ----

  function timeText(iso) {
    var t = Date.parse(iso);
    return isNaN(t) ? "" : new Date(t).toLocaleString();
  }

  function renderState(data) {
    var nameError = get(data, ["name_error"]);
    $("name-error").textContent = typeof nameError === "string" && nameError ? "Open Waters did not accept this name: " + nameError : "";

    var change = get(data, ["last_change"]);
    var box = $("last-change");
    var message = get(change, ["message"]);
    var ok = get(change, ["ok"]);
    if (!change || (ok !== true && ok !== false)) {
      box.hidden = true;
      box.textContent = "";
      return;
    }
    var when = timeText(get(change, ["at"]));
    var text = ok
      ? "The last change was applied" + (when ? " on " + when : "") + "."
      : (typeof message === "string" && message ? message : "The last change could not be applied.") + (when ? " (" + when + ")" : "");
    if (ok && typeof message === "string" && message) text += " " + message;
    box.textContent = text;
    box.dataset.tone = ok ? "ok" : "bad";
    box.hidden = false;
  }

  function same(a, b) {
    return JSON.stringify(a) === JSON.stringify(b);
  }

  // A file the device writes, read fresh each time, giving up after a few seconds on a link that does not answer.
  function getFile(path) {
    var opts = { cache: "no-store" };
    if (typeof AbortController === "function") {
      var ctl = new AbortController();
      opts.signal = ctl.signal;
      setTimeout(function () { ctl.abort(); }, REQUEST_TIMEOUT_MS);
    }
    return fetch(path + "?t=" + Date.now(), opts);
  }

  function poll(first) {
    return getFile("/static/settings.json")
      .then(function (r) {
        if (r.status === 404) return {};
        if (!r.ok) throw new Error("settings " + r.status);
        return r.json();
      })
      .then(function (data) {
        data = data && typeof data === "object" ? data : {};
        lastData = data;
        var settings = normalize(get(data, ["settings"]));
        if (pending) {
          var at = get(data, ["last_change", "at"]);
          // The device reports on each change it tries, so a new report means it has dealt with the saved one.
          if (same(settings, pending) || (at && at !== pendingSince)) pending = null;
        }
        if (first || (!dirty && !pending)) fillForm(settings);
        renderState(data);
        renderCountry(settings.wifi_country);
        renderWifiOutcome(data);
      })
      .catch(function () {
        // A missing or unreadable file is treated as defaults on first load, so the form is still usable.
        if (first) fillForm(normalize(null));
      });
  }

  // ---- Save ----

  function save(e) {
    e.preventDefault();
    var err = $("form-error");
    var result = $("save-result");
    err.textContent = "";
    result.textContent = "";
    var settings;
    try {
      settings = readForm();
    } catch (ex) {
      err.textContent = ex.message;
      if (ex.field) ex.field.focus();
      return;
    }
    var button = $("save");
    button.disabled = true;
    fetch("/settings", {
      method: "POST",
      headers: { "Content-Type": "application/json", "X-Openwaters-Request": "1" },
      body: JSON.stringify(settings)
    })
      .then(function (r) {
        if (r.status === 202) {
          pending = settings;
          pendingSince = get(lastData, ["last_change", "at"]);
          dirty = false;
          result.textContent = "Saved. The receiver applies the change within a couple of minutes.";
          return;
        }
        if (r.status === 400) {
          return r.json().then(function (body) {
            err.textContent = typeof get(body, ["error"]) === "string" ? body.error : "The receiver did not accept these settings.";
          }, function () {
            err.textContent = "The receiver did not accept these settings.";
          });
        }
        err.textContent = "The receiver did not accept these settings (error " + r.status + "). Reload the page and try again.";
      })
      .catch(function () {
        err.textContent = "Could not reach the receiver. Nothing was saved. Check your connection and try again.";
      })
      .then(function () { button.disabled = false; });
  }

  // ---- Wi-Fi ----

  // What the receiver last reported about joining a network, when the host clicked Join. A different report is the outcome of their click.
  var wifiWaiting = false;
  var wifiBefore = null;
  var wifiSent = null;
  var wifiChosen = null; // { ssid, security, other }
  // Undefined until the first read of the list, null when it cannot be read.
  var wifiList;
  var wifiShownKey = null;

  function currentWifi() {
    return get(lastStatus, ["network", "mode"]) === "wifi" && typeof get(lastStatus, ["network", "name"]) === "string" ? lastStatus.network.name : "";
  }

  function renderWifiNow() {
    var mode = get(lastStatus, ["network", "mode"]);
    var name = currentWifi();
    var p = $("wifi-now");
    p.textContent = "";
    // The list marks the network the receiver is on, so the sentence is for when the list cannot.
    var listed = !!name && Array.isArray(wifiList) && wifiList.some(function (n) { return n.ssid === name; });
    p.hidden = listed;
    if (listed) return;
    if (mode === "wifi" && name) {
      p.appendChild(document.createTextNode("The receiver is on the Wi-Fi network "));
      p.appendChild(el("strong", name));
      p.appendChild(document.createTextNode("."));
    } else if (mode === "wifi") {
      p.textContent = "The receiver is on Wi-Fi.";
    } else if (mode === "ethernet") {
      p.textContent = "The receiver is using a wired connection.";
    } else if (mode === "setup") {
      p.textContent = "The receiver is waiting for Wi-Fi setup on its setup network.";
    } else if (mode === "offline") {
      p.textContent = "The receiver is not connected to a network.";
    } else {
      p.textContent = "Cannot tell which network the receiver is on right now.";
    }
  }

  // Leaves the list alone while the host is typing a password, and draws it when they go back.
  function renderWifiList() {
    renderWifiNow();
    if ($("wifi-pick").hidden || wifiList === undefined) return;
    var current = currentWifi();
    var msg = $("wifi-msg");
    if (wifiList === null) {
      var text = "The receiver has not listed the networks in range yet. Use My network is not listed to type the name.";
      if (msg.textContent !== text) msg.textContent = text;
      $("wifi-networks").textContent = "";
      wifiShownKey = null;
      return;
    }
    var key = JSON.stringify([wifiList, current]);
    if (key === wifiShownKey) return;
    wifiShownKey = key;
    var count = shared.drawNetworks($("wifi-networks"), wifiList, chooseWifi, current);
    var words = count ? "Networks in range. Choose one to move the receiver to it." : "No networks in range. Use My network is not listed to type the name.";
    if (msg.textContent !== words) msg.textContent = words;
  }

  function pollNetworks() {
    return getFile("/static/networks.json")
      .then(function (r) {
        if (!r.ok) throw new Error("networks " + r.status);
        return r.json();
      })
      .then(function (data) {
        var list = get(data, ["networks"]);
        if (!Array.isArray(list)) throw new Error("networks is not a list");
        wifiList = shared.cleanNetworks(list);
      })
      .catch(function () { wifiList = null; })
      .then(renderWifiList);
  }

  function chooseWifi(ssid, security, other) {
    var note = $("wifi-pick-note");
    note.textContent = "";
    if (security === "enterprise") {
      // The page has no username field, and a work or school network is set up only on the setup network.
      note.textContent = ssid + " needs a username. It can only be set up from the receiver's setup network.";
      return;
    }
    wifiChosen = { ssid: ssid, security: security, other: !!other };
    $("wifi-join-name").textContent = other ? "My network is not listed" : ssid;
    $("wifi-ssid").value = "";
    $("wifi-pass").value = "";
    $("wifi-show").checked = false;
    $("wifi-pass").type = "password";
    $("wifi-error").textContent = "";
    $("wifi-ssid-field").hidden = !other;
    $("wifi-pass-field").hidden = security === "none";
    $("wifi-pass-label").textContent = other ? "Password (leave empty if there is none)" : "Password";
    $("wifi-pick").hidden = true;
    $("wifi-join").hidden = false;
    (other ? $("wifi-ssid") : security === "none" ? $("wifi-submit") : $("wifi-pass")).focus();
  }

  function wifiBack() {
    // A password never lingers in a hidden field.
    $("wifi-pass").value = "";
    $("wifi-join").hidden = true;
    $("wifi-sent").hidden = true;
    $("wifi-pick").hidden = false;
    $("wifi-pick-note").textContent = "";
    renderWifiList();
    var buttons = $("wifi-networks").querySelectorAll("button");
    for (var i = 0; i < buttons.length; i++) {
      if (wifiChosen && !wifiChosen.other && buttons[i].getAttribute("data-ssid") === wifiChosen.ssid) { buttons[i].focus(); return; }
    }
    $("wifi-other").focus();
  }

  function utf8Length(text) {
    if (typeof TextEncoder === "function") return new TextEncoder().encode(text).length;
    return unescape(encodeURIComponent(text)).length;
  }

  // The same rules the receiver checks: WPA takes 8 to 63 plain characters, or a 64-digit key.
  function goodPassword(pass) {
    return pass === "" || /^[\x20-\x7e]{8,63}$/.test(pass) || /^[0-9A-Fa-f]{64}$/.test(pass);
  }

  function submitWifi(e) {
    e.preventDefault();
    var err = $("wifi-error");
    var ssid = wifiChosen.other ? $("wifi-ssid").value.trim() : wifiChosen.ssid;
    var pass = wifiChosen.security === "none" ? "" : $("wifi-pass").value;
    function stop(text, field) {
      err.textContent = text;
      field.focus();
    }
    if (!ssid) return stop("Enter the network name.", $("wifi-ssid"));
    if (/[\x00-\x1f\x7f-\x9f\u2028\u2029]/.test(ssid)) return stop("The network name must be on one line, without special characters.", $("wifi-ssid"));
    if (utf8Length(ssid) > 32) return stop("That network name is too long. Wi-Fi network names are at most 32 characters.", $("wifi-ssid"));
    if (!wifiChosen.other && wifiChosen.security !== "none" && !pass) return stop("Enter the password.", $("wifi-pass"));
    if (!goodPassword(pass)) return stop("Wi-Fi passwords are 8 to 63 characters, using letters without accents, numbers, spaces and symbols. Check the password.", $("wifi-pass"));
    err.textContent = "";

    var button = $("wifi-submit");
    button.disabled = true;
    var before = get(lastData, ["wifi_change", "time"]);
    fetch("/wifi", {
      method: "POST",
      headers: { "Content-Type": "application/json", "X-Openwaters-Request": "1" },
      body: JSON.stringify({ ssid: ssid, password: pass })
    })
      .then(function (r) {
        if (r.status === 202) {
          $("wifi-pass").value = "";
          wifiWaiting = true;
          wifiBefore = typeof before === "string" ? before : null;
          wifiSent = ssid;
          var names = document.querySelectorAll(".wifi-sent-ssid");
          for (var i = 0; i < names.length; i++) names[i].textContent = ssid;
          $("wifi-outcome").textContent = "";
          $("wifi-join").hidden = true;
          $("wifi-sent").hidden = false;
          $("wifi-sent").focus();
          return;
        }
        if (r.status === 400 || r.status === 409) {
          return r.json().then(function (body) {
            err.textContent = typeof get(body, ["error"]) === "string" ? body.error : "The receiver did not accept this network.";
          }, function () {
            err.textContent = "The receiver did not accept this network.";
          });
        }
        err.textContent = "The receiver did not accept this network (error " + r.status + "). Reload the page and try again.";
      })
      .catch(function () {
        err.textContent = "Could not reach the receiver. Nothing was changed. Check your connection and try again.";
      })
      .then(function () { button.disabled = false; });
  }

  function renderWifiOutcome(data) {
    if (!wifiWaiting) return;
    var change = get(data, ["wifi_change"]);
    var time = get(change, ["time"]);
    var ok = get(change, ["ok"]);
    // Only a report on the network sent from here, made after the click: an earlier attempt, or one from another page, is not this one.
    if (get(change, ["ssid"]) !== wifiSent || typeof time !== "string" || time === wifiBefore || (ok !== true && ok !== false)) return;
    wifiWaiting = false;
    var ssid = typeof get(change, ["ssid"]) === "string" ? change.ssid : "the network";
    var message = get(change, ["message"]);
    var box = $("wifi-outcome");
    box.textContent = typeof message === "string" && message ? message : ok ? "The receiver joined " + ssid + "." : "The receiver could not join " + ssid + ".";
    box.dataset.tone = ok ? "ok" : "bad";
  }

  // ---- Wi-Fi country ----

  // The country the receiver has, as far as this page knows: what settings.json last reported, or what was last saved here.
  var savedCountry = "";
  // What settings.json last reported, so an older copy read before a save shows up does not undo the select.
  var fileCountry = null;
  var countrySaving = false;

  function renderCountry(code) {
    if (code === fileCountry) return;
    fileCountry = code;
    savedCountry = code;
    if (!countrySaving) shared.setCountry($("wifi-country"), code);
  }

  function saveCountry() {
    var select = $("wifi-country");
    var status = $("wifi-country-status");
    var code = select.value;
    // The receiver keeps a country once it has one, so picking the empty choice only puts the saved one back.
    if (!/^[A-Z]{2}$/.test(code)) {
      shared.setCountry(select, savedCountry);
      return;
    }
    countrySaving = true;
    status.dataset.tone = "";
    status.textContent = "Saving...";
    fetch("/wifi-country", {
      method: "POST",
      headers: { "Content-Type": "application/json", "X-Openwaters-Request": "1" },
      body: JSON.stringify({ wifi_country: code })
    })
      .then(function (r) {
        if (r.status === 202) {
          savedCountry = code;
          status.textContent = "Saved.";
          return;
        }
        throw new Error("wifi-country " + r.status);
      })
      .catch(function () {
        status.dataset.tone = "bad";
        status.textContent = "The country was not saved. Check your connection and try again.";
        shared.setCountry(select, savedCountry);
      })
      .then(function () { countrySaving = false; });
  }

  // ---- Status: Wi-Fi and remote support ----

  function renderRemote(s) {
    var connected = get(s, ["tailscale"]) === "Running";
    var code = get(s, ["tailscale_code"]);
    var hasCode = !connected && typeof code === "string" && code !== "";
    $("remote-connected").hidden = !connected;
    $("remote-code-box").hidden = !hasCode;
    $("remote-off").hidden = connected || hasCode;
    // Only rewritten when it changes, so a host selecting the code to copy it does not lose the selection on the next poll.
    var codeEl = $("remote-code");
    if (codeEl.textContent !== (hasCode ? code : "")) codeEl.textContent = hasCode ? code : "";
  }

  // Resolves to the status, or null when it cannot be read. Keeps the last good status on failure.
  function loadStatus() {
    return getFile("/static/status.json")
      .then(function (r) {
        if (!r.ok) throw new Error("status " + r.status);
        return r.json();
      })
      .then(function (data) {
        lastStatus = data && typeof data === "object" ? data : null;
        return lastStatus;
      })
      .catch(function () { return null; });
  }

  function pollStatus() {
    return loadStatus().then(function () {
      try {
        renderWifiNow();
        renderWifiList();
        renderRemote(lastStatus);
      } catch (e) { /* a bad status file must never break the page */ }
    });
  }

  // ---- Reset ----

  function shortIdOf(s) {
    var id = get(s, ["short_id"]);
    return typeof id === "string" && id ? id : null;
  }

  // The setup network is named after the station, and a reset makes a new station, so its name is known only once the receiver reports the new short ID.
  function showResetDone(newId) {
    var p = $("reset-done-text");
    p.textContent = "";
    p.appendChild(document.createTextNode("The receiver is resetting. On your phone, join the Wi-Fi network "));
    if (newId) {
      p.appendChild(el("strong", "OpenWaters-" + newId));
    } else {
      p.appendChild(document.createTextNode("that starts with "));
      p.appendChild(el("strong", "OpenWaters-"));
    }
    p.appendChild(document.createTextNode(" to set up."));
  }

  function every(fn, ms) {
    if (!resetting) timers.push(setInterval(fn, ms));
  }

  function resetStarted(oldId) {
    resetting = true;
    timers.forEach(clearInterval);
    timers = [];
    $("wifi-pass").value = "";
    var children = document.querySelector("main").children;
    for (var i = 0; i < children.length; i++) children[i].hidden = children[i].id !== "reset-done";
    showResetDone(null);
    $("reset-done").focus();
    // The receiver stops answering soon after it has the new ID, and failed reads are expected; the last thing shown stays.
    var timer = setInterval(function () {
      loadStatus().then(function (s) {
        var id = shortIdOf(s);
        if (!timer || !oldId || !id || id === oldId) return;
        clearInterval(timer);
        timer = null;
        showResetDone(id);
      });
    }, RESET_POLL_MS);
  }

  function initReset() {
    var open = $("reset-open");
    var box = $("reset-confirm");
    var result = $("reset-result");
    var go = $("reset-go");

    function toggle(show) {
      box.hidden = !show;
      open.hidden = show;
      open.setAttribute("aria-expanded", String(show));
      (show ? go : open).focus();
    }
    open.addEventListener("click", function () { result.textContent = ""; toggle(true); });
    $("reset-cancel").addEventListener("click", function () { toggle(false); });

    go.addEventListener("click", function () {
      go.disabled = true;
      result.textContent = "";
      var oldId = null;
      // The short ID right before the reset, so the new one can be told apart from it.
      loadStatus()
        .then(function () {
          oldId = shortIdOf(lastStatus);
          return fetch("/start-over", {
            method: "POST",
            headers: { "Content-Type": "application/json", "X-Openwaters-Request": "1" },
            body: JSON.stringify({ identity: true })
          });
        })
        .then(function (r) {
          if (r.status !== 202) throw new Error("start-over " + r.status);
          resetStarted(oldId);
        })
        .catch(function () {
          result.textContent = "The receiver did not reset. Nothing was changed. Try again in a moment.";
        })
        .then(function () { go.disabled = false; });
    });
  }

  // ---- Start ----

  shared.fillCountries($("wifi-country"));
  $("wifi-country").addEventListener("change", saveCountry);
  $("gain-mode").addEventListener("change", showGainValue);
  $("settings").addEventListener("input", function () { dirty = true; });
  $("settings").addEventListener("change", function () { dirty = true; });
  $("settings").addEventListener("submit", save);
  $("add-output").addEventListener("click", function () {
    if ($("outputs").children.length >= MAX_OUTPUTS) return;
    dirty = true;
    addOutput({ type: "udp", host: "", port: "" }).focus();
  });

  $("wifi-other").addEventListener("click", function () { chooseWifi("", "wpa", true); });
  $("wifi-join").addEventListener("submit", submitWifi);
  $("wifi-cancel").addEventListener("click", wifiBack);
  $("wifi-again").addEventListener("click", wifiBack);
  $("wifi-show").addEventListener("change", function (e) {
    $("wifi-pass").type = e.target.checked ? "text" : "password";
  });
  initReset();

  poll(true).then(function () {
    every(function () { poll(false); }, POLL_MS);
  });
  pollStatus().then(pollNetworks).then(function () {
    every(pollStatus, STATUS_POLL_MS);
    every(pollNetworks, POLL_MS);
  });
})();
