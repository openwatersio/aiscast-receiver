(function () {
  "use strict";

  var POLL_MS = 15000;
  var STALE_MS = 5 * 60 * 1000;
  var UNKNOWN = "Unknown";

  var $ = function (id) { return document.getElementById(id); };
  var lastStatus = null;
  var pollFailed = false;
  var chosen = null; // { ssid, security, other }
  // True when this page is served by the receiver's own setup network, where the device clock is usually wrong.
  var setupMode = false;
  var RETRY_MS = 1000;
  var RETRIES = 3;
  var NETWORKS_POLL_MS = 3000;
  var REQUEST_TIMEOUT_MS = 5000;

  // Everything that comes from JSON or a network name goes through textContent, never innerHTML.
  function el(tag, text, cls) {
    var node = document.createElement(tag);
    if (text != null) node.textContent = text;
    if (cls) node.className = cls;
    return node;
  }

  // Status files can be partial or from a different version, so every read tolerates missing parts.
  function get(obj, path) {
    var cur = obj;
    for (var i = 0; i < path.length; i++) {
      if (cur == null || typeof cur !== "object") return null;
      cur = cur[path[i]];
    }
    return cur === undefined ? null : cur;
  }

  function shortId() {
    var id = get(lastStatus, ["short_id"]);
    return typeof id === "string" && id ? id : null;
  }

  function apName() {
    var id = shortId();
    return "OpenWaters-" + (id || "SETUP");
  }

  // A new station identity changes the short ID, and the setup network's name is built from it, so the current name would be wrong.
  function newApDescription() {
    return "a network whose name starts with OpenWaters- and ends in a new four-character code";
  }

  // ---- Status ----

  function verdict(s) {
    if (!s) return ["Status is not available yet", "warn"];
    var mode = get(s, ["network", "mode"]);
    if (mode === "setup") return ["Waiting for Wi-Fi setup", "warn"];
    if (mode === "offline") return ["Not connected to a network", "bad"];
    if (get(s, ["internet"]) === false) return ["No internet connection", "bad"];
    if (get(s, ["receiver", "detected"]) === false) return ["No radio receiver found", "bad"];
    if (get(s, ["open_waters"]) === false) return ["Cannot reach Open Waters", "bad"];
    var state = get(s, ["ais_catcher", "state"]);
    if (state === "restarting") return ["The radio software is restarting", "warn"];
    var agentOk = get(s, ["agent", "ok"]);
    // A null agent result means the device software has not finished a run yet. On first boot the radio software is still being downloaded, which can take several minutes, so that is not an error.
    if (state === "missing") return agentOk === null ? ["Starting up", "neutral"] : ["The radio software is not running", "bad"];
    if (agentOk === false) return ["Not sending to Open Waters", "bad"];
    if (state === "running" && agentOk !== false) return ["Feeding Open Waters", "ok"];
    return ["Working, but the status is incomplete", "warn"];
  }

  function yesNo(v, yes, no) {
    return v === true ? yes : v === false ? no : UNKNOWN;
  }

  function networkText(s) {
    var mode = get(s, ["network", "mode"]);
    var name = get(s, ["network", "name"]);
    var addr = get(s, ["network", "address"]);
    var kind = { wifi: "Wi-Fi", ethernet: "Ethernet", setup: "Setup network", offline: "Not connected" }[mode];
    if (!kind) return UNKNOWN;
    var parts = [kind];
    if (name && mode === "wifi") parts[0] = "Wi-Fi: " + name;
    if (addr) parts.push(addr);
    return parts.join(", ");
  }

  function messagesText(s) {
    var total = get(s, ["ais_catcher", "messages"]);
    var last = get(s, ["ais_catcher", "messages_last_minute"]);
    if (typeof total !== "number" && typeof last !== "number") return UNKNOWN;
    var parts = [];
    if (typeof total === "number") parts.push(total.toLocaleString() + " in total");
    if (typeof last === "number") parts.push(last.toLocaleString() + " in the last minute");
    return parts.join(", ");
  }

  function ago(iso) {
    var t = Date.parse(iso);
    if (isNaN(t)) return { text: UNKNOWN, old: false };
    var sec = Math.max(0, Math.round((Date.now() - t) / 1000));
    var text;
    if (sec < 45) text = "Just now";
    else if (sec < 90) text = "1 minute ago";
    else if (sec < 3600) text = Math.round(sec / 60) + " minutes ago";
    else if (sec < 86400) text = Math.round(sec / 3600) + (Math.round(sec / 3600) === 1 ? " hour ago" : " hours ago");
    else text = Math.round(sec / 86400) + (Math.round(sec / 86400) === 1 ? " day ago" : " days ago");
    var old = Date.now() - t > STALE_MS;
    return { text: old ? text + ". This reading may be out of date." : text, old: old };
  }

  function renderStatus() {
    var s = lastStatus;
    var v = verdict(s);
    var verdictEl = $("verdict");
    verdictEl.textContent = v[0];
    verdictEl.dataset.tone = v[1];
    $("receiver-name").textContent = shortId() ? "Receiver " + shortId() : "Receiver";
    document.title = shortId() ? "Receiver " + shortId() + " - Open Waters" : "Open Waters receiver";

    var detected = get(s, ["receiver", "detected"]);
    // The device clock is usually wrong on the setup network (no network time, no clock battery), so its age would be a false warning.
    var inSetup = setupMode || get(s, ["network", "mode"]) === "setup";
    var updated = s ? ago(get(s, ["updated"])) : { text: UNKNOWN, old: false };
    var updatedText = updated.text;
    if (pollFailed) {
      updatedText += s ? ". Cannot reach the receiver right now." : "";
    }
    var rows = [
      ["Network", networkText(s)],
      ["Internet", yesNo(get(s, ["internet"]), "Connected", "Not connected")],
      ["Open Waters", yesNo(get(s, ["open_waters"]), "Reachable", "Not reachable")],
      ["Radio receiver", yesNo(detected, "Found", "Not found")],
      ["Messages heard", messagesText(s)],
      ["Software version", get(s, ["version"]) || UNKNOWN]
    ];
    if (!inSetup) rows.push(["Last updated", updatedText, updated.old || pollFailed]);
    var list = $("readings");
    list.textContent = "";
    rows.forEach(function (r) {
      var group = el("div");
      group.appendChild(el("dt", r[0]));
      group.appendChild(el("dd", String(r[1]), r[2] ? "warn" : ""));
      list.appendChild(group);
    });

    var devices = get(s, ["receiver", "devices"]);
    var devList = $("devices");
    devList.textContent = "";
    if (Array.isArray(devices) && devices.length) {
      devices.forEach(function (d) { devList.appendChild(el("li", String(d))); });
      $("devices-box").hidden = false;
    } else {
      $("devices-box").hidden = true;
    }

    // The setup network's server has no settings page.
    $("settings-link").hidden = inSetup;

    var station = get(s, ["station"]);
    var link = $("station-link");
    if (typeof station === "string" && station) {
      link.href = "https://openwaters.io/ais/stations/" + encodeURIComponent("station:" + station);
      link.hidden = false;
    } else {
      link.hidden = true;
    }

    renderRemote(s);
    $("waiting-ap").textContent = apName();
    updateResetText();
  }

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

  // Resolves to the parsed status, or null when it cannot be read. Keeps the last good status on failure.
  function loadStatus() {
    return timedFetch("/static/status.json?t=" + Date.now())
      .then(function (r) {
        if (!r.ok) throw new Error("status " + r.status);
        return r.json();
      })
      .then(function (data) {
        lastStatus = data && typeof data === "object" ? data : null;
        pollFailed = false;
        return lastStatus;
      })
      .catch(function () { pollFailed = true; return null; });
  }

  function poll() {
    loadStatus().then(function () {
      try { renderStatus(); } catch (e) { /* a bad status file must never break the page */ }
    });
  }

  // A request that never answers would hang mode detection, so give up after a few seconds.
  function timedFetch(url, options) {
    options = options || {};
    options.cache = "no-store";
    if (typeof AbortController === "function") {
      var ctl = new AbortController();
      options.signal = ctl.signal;
      setTimeout(function () { ctl.abort(); }, REQUEST_TIMEOUT_MS);
    }
    return fetch(url, options);
  }

  function wait(ms) {
    return new Promise(function (resolve) { setTimeout(resolve, ms); });
  }

  // ---- Wi-Fi setup (only on the receiver's own setup network) ----

  // Resolves to { mode: "setup", list }, { mode: "home" } for a 404, or null for any other failure.
  function probeNetworks() {
    return timedFetch("/networks")
      .then(function (r) {
        if (r.status === 404) return { mode: "home" };
        if (!r.ok) throw new Error("networks " + r.status);
        return r.json().then(function (list) {
          if (!Array.isArray(list)) throw new Error("not a list");
          return { mode: "setup", list: list };
        });
      })
      .catch(function () { return null; });
  }

  // Used when the status file says this is the setup network but /networks has not answered yet.
  function waitForNetworks() {
    $("networks-msg").textContent = "Looking for Wi-Fi networks...";
    probeNetworks().then(function (res) {
      if (res && res.mode === "setup") showNetworks(res.list);
      else if (!res) setTimeout(waitForNetworks, NETWORKS_POLL_MS);
    });
  }

  function showNetworks(list) {
    var ul = $("networks");
    ul.textContent = "";
    var count = 0;
    list.forEach(function (n) {
      if (!n || typeof n.ssid !== "string" || !n.ssid) return;
      count++;
      var btn = el("button");
      btn.type = "button";
      btn.appendChild(el("span", n.ssid, "name"));
      var secure = n.security && n.security !== "none";
      if (secure) {
        var lock = el("span", null, "lock");
        // Static icon markup only; no data is ever interpolated into it.
        lock.innerHTML = '<svg width="16" height="16" viewBox="0 0 16 16" aria-hidden="true" fill="currentColor"><path d="M8 1a3.5 3.5 0 0 0-3.5 3.5V6H4a1 1 0 0 0-1 1v7a1 1 0 0 0 1 1h8a1 1 0 0 0 1-1V7a1 1 0 0 0-1-1h-.5V4.5A3.5 3.5 0 0 0 8 1zm-2 3.5a2 2 0 1 1 4 0V6H6z"/></svg>';
        lock.appendChild(document.createTextNode(n.security === "enterprise" ? "Work or school" : "Password"));
        btn.appendChild(lock);
      } else {
        btn.appendChild(el("span", "Open", "lock"));
      }
      btn.addEventListener("click", function () { choose(n.ssid, n.security || "wpa", false); });
      var li = el("li");
      li.appendChild(btn);
      ul.appendChild(li);
    });
    $("networks-msg").textContent = count ? "Choose your Wi-Fi network." : "No networks found. Move the receiver closer to your router, or use My network is not listed.";
  }

  function choose(ssid, security, other) {
    chosen = { ssid: ssid, security: security, other: other };
    $("join-name").textContent = other ? "My network is not listed" : ssid;
    $("join-ssid").value = "";
    $("join-identity").value = "";
    $("join-pass").value = "";
    $("join-show").checked = false;
    $("join-pass").type = "password";
    $("join-error").textContent = "";
    $("other-field").hidden = !other;
    $("identity-field").hidden = security !== "enterprise";
    $("pass-field").hidden = security === "none";
    $("join-pass-label").textContent = other ? "Password (leave empty if there is none)" : "Password";
    $("setup-pick").hidden = true;
    $("join").hidden = false;
    var first = other ? $("join-ssid") : security === "enterprise" ? $("join-identity") : security === "none" ? $("join-submit") : $("join-pass");
    first.focus();
  }

  function backToList() {
    // Drop anything typed so a password never lingers in a hidden field.
    $("join-pass").value = "";
    $("join").hidden = true;
    $("setup-pick").hidden = false;
  }

  function submitJoin(e) {
    e.preventDefault();
    var err = $("join-error");
    var ssid = chosen.other ? $("join-ssid").value.trim() : chosen.ssid;
    var identity = chosen.security === "enterprise" ? $("join-identity").value.trim() : "";
    var pass = chosen.security === "none" ? "" : $("join-pass").value;
    if (!ssid) { err.textContent = "Enter the network name."; $("join-ssid").focus(); return; }
    if (chosen.security === "enterprise" && !identity) { err.textContent = "Enter your username."; $("join-identity").focus(); return; }
    if (!chosen.other && chosen.security !== "none" && !pass) { err.textContent = "Enter the password."; $("join-pass").focus(); return; }
    err.textContent = "";

    var body = new URLSearchParams();
    body.set("ssid", ssid);
    body.set("identity", identity);
    body.set("passphrase", pass);
    var submit = $("join-submit");
    submit.disabled = true;
    fetch("/connect", {
      method: "POST",
      headers: { "Content-Type": "application/x-www-form-urlencoded" },
      body: body.toString()
    })
      .then(function (r) {
        if (!r.ok) throw new Error("connect " + r.status);
        $("join-pass").value = "";
        $("waiting-name").textContent = ssid;
        $("setup-pick").hidden = true;
        $("join").hidden = true;
        $("waiting").hidden = false;
        $("waiting").scrollIntoView();
      })
      .catch(function () {
        err.textContent = "The receiver did not accept that. Check your connection to the setup network and try again.";
      })
      .then(function () { submit.disabled = false; });
  }

  function initSetup() {
    $("setup").hidden = false;
    $("other").addEventListener("click", function () { choose("", "wpa", true); });
    $("join").addEventListener("submit", submitJoin);
    $("join-cancel").addEventListener("click", backToList);
    $("join-show").addEventListener("change", function (e) {
      $("join-pass").type = e.target.checked ? "text" : "password";
    });
  }

  // ---- Start over (only on the home network) ----

  function updateResetText() {
    var span = $("reset-ap");
    var box = $("reset-identity");
    if (span) span.textContent = box && box.checked ? newApDescription() : "its setup network, " + apName();
  }

  function initHome() {
    var mapLink = $("map-link");
    mapLink.href = "http://" + location.hostname + ":8100/";
    mapLink.hidden = false;
    $("reset").hidden = false;

    var open = $("reset-open");
    var box = $("reset-confirm");
    var result = $("reset-result");
    var go = $("reset-go");
    $("reset-identity").addEventListener("change", updateResetText);
    updateResetText();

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
      var newIdentity = $("reset-identity").checked;
      result.textContent = "";
      fetch("/start-over", {
        method: "POST",
        headers: { "Content-Type": "application/json", "X-Openwaters-Request": "1" },
        body: JSON.stringify({ identity: newIdentity })
      })
        .then(function (r) {
          if (r.status !== 202) throw new Error("start-over " + r.status);
          box.hidden = true;
          open.hidden = true;
          result.textContent = "The receiver is starting over. On your phone, join " + (newIdentity ? newApDescription() : "the Wi-Fi network " + apName()) + " to set up Wi-Fi again. This page will stop working until then.";
        })
        .catch(function () {
          result.textContent = "The receiver did not start over. Nothing was changed. Try again in a moment.";
        })
        .then(function () { go.disabled = false; });
    });
  }

  // ---- Start ----

  // Only the setup network answers /networks, and the home server answers 404, so that is how we know where we are. Any other failure may be a passing glitch on a weak link, so retry before falling back to the status file.
  function detect(retriesLeft) {
    return probeNetworks().then(function (res) {
      if (res) return res;
      if (retriesLeft > 0) return wait(RETRY_MS).then(function () { return detect(retriesLeft - 1); });
      return loadStatus().then(function (data) {
        return get(data, ["network", "mode"]) === "setup" ? { mode: "setup", list: null } : { mode: "home" };
      });
    });
  }

  detect(RETRIES)
    .then(function (res) {
      if (res.mode === "setup") {
        setupMode = true;
        initSetup();
        if (res.list) showNetworks(res.list);
        else waitForNetworks();
      } else {
        initHome();
      }
    })
    .then(function () {
      poll();
      setInterval(poll, POLL_MS);
    });
})();
