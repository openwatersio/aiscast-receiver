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
  var LIVE_POLL_MS = 10000;
  // A list file whose time has not moved for this long is no longer being kept up to date.
  var LIVE_STALE_MS = 60000;
  var COUNTRY_TIMEOUT_MS = 3000;
  // How long the receiver gets to apply a country before the join goes ahead without knowing it has.
  var COUNTRY_SETTLE_MS = 10000;
  // On the setup network the receiver's own server takes the country on this port, because wifi-connect has port 80.
  var COUNTRY_PORT = 8080;
  var shared = window.OpenWaters;
  // wifi-connect's list, made once before the setup network started.
  var startList = null;
  // The receiver's own list, and when its time last moved by this phone's clock.
  var live = { list: null, updated: null, movedAt: 0 };
  var shownKey = null;
  var countryTouched = false;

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

    $("waiting-ap").textContent = apName();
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
    if (shownKey === null) $("networks-msg").textContent = "Looking for Wi-Fi networks...";
    probeNetworks().then(function (res) {
      if (res && res.mode === "setup") {
        startList = shared.cleanNetworks(res.list);
        refreshNetworks();
      } else if (!res) setTimeout(waitForNetworks, NETWORKS_POLL_MS);
    });
  }

  function liveFresh() {
    return live.list !== null && Date.now() - live.movedAt <= LIVE_STALE_MS;
  }

  function setText(node, text) {
    // Rewriting the same words would make a screen reader read them out again.
    if (node.textContent !== text) node.textContent = text;
  }

  // Draws the receiver's own list while it is kept up to date, else wifi-connect's. Leaves the list alone while someone is joining a network, and draws it when they go back.
  function refreshNetworks() {
    if ($("setup-pick").hidden) return;
    var list = liveFresh() ? live.list : startList;
    if (list === null) return;
    setText($("networks-note"), liveFresh()
      ? "The list updates as the receiver looks for networks."
      : "This list was made when the setup network started. If your network is missing, move the receiver closer to your router, then unplug the receiver and plug it back in. It will look again.");
    var key = JSON.stringify(list);
    if (key === shownKey) return;
    shownKey = key;
    var count = shared.drawNetworks($("networks"), list, function (ssid, security) { choose(ssid, security, false); });
    setText($("networks-msg"), count ? "Choose your Wi-Fi network." : "No networks found. Move the receiver closer to your router, or use My network is not listed.");
  }

  function pollLive() {
    timedFetch("/static/networks.json?t=" + Date.now())
      .then(function (r) {
        if (!r.ok) throw new Error("networks.json " + r.status);
        return r.json();
      })
      .then(function (data) {
        var list = get(data, ["networks"]);
        var updated = get(data, ["updated"]);
        if (!Array.isArray(list) || typeof updated !== "string" || !updated) throw new Error("networks.json is incomplete");
        // The device clock is usually wrong on the setup network, so only whether the time moves is used, never the time itself.
        if (updated !== live.updated) {
          live.updated = updated;
          live.movedAt = Date.now();
        }
        live.list = shared.cleanNetworks(list);
      })
      .catch(function () {
        live.list = null;
        live.updated = null;
      })
      .then(function () {
        try { refreshNetworks(); } catch (e) { /* a bad list must never break the page */ }
      });
  }

  // The country saved on the receiver, if any, unless the person has already picked one.
  function loadCountry() {
    timedFetch("/static/settings.json?t=" + Date.now())
      .then(function (r) {
        if (!r.ok) throw new Error("settings " + r.status);
        return r.json();
      })
      .then(function (data) {
        var code = get(data, ["settings", "wifi_country"]);
        if (!countryTouched && typeof code === "string" && /^[A-Z]{2}$/.test(code)) shared.setCountry($("setup-country"), code);
      })
      .catch(function () { /* the country is optional */ });
  }

  // The receiver saves a country after it has set the radio to it, and publishes its settings after it has set the radio's country, so the settings file showing
  // the chosen country is the sign that the join can start. Never rejects.
  function countryApplied() {
    var want = $("setup-country").value;
    var until = Date.now() + COUNTRY_SETTLE_MS;
    function look() {
      return timedFetch("/static/settings.json")
        .then(function (r) { return r.ok ? r.json() : null; })
        .catch(function () { return null; })
        .then(function (file) {
          if (get(file, ["settings", "wifi_country"]) === want || Date.now() >= until) return null;
          return wait(500).then(look);
        });
    }
    return look();
  }

  // Resolves to whether the receiver took the country, never rejects: the country is optional and must never stop someone joining.
  function sendCountry() {
    var code = $("setup-country").value;
    if (!/^[A-Z]{2}$/.test(code)) return Promise.resolve(false);
    var host = location.hostname.indexOf(":") >= 0 ? "[" + location.hostname + "]" : location.hostname;
    // Another port is another origin, so this is a plain-text request with no headers of its own, which the browser sends without asking first.
    var options = { method: "POST", headers: { "Content-Type": "text/plain" }, body: code };
    var timer = null;
    if (typeof AbortController === "function") {
      var ctl = new AbortController();
      options.signal = ctl.signal;
      timer = setTimeout(function () { ctl.abort(); }, COUNTRY_TIMEOUT_MS);
    }
    return fetch("http://" + host + ":" + COUNTRY_PORT + "/wifi-country", options)
      .then(function (r) { return r.status === 202; }, function () { return false; })
      .then(function (taken) {
        if (timer) clearTimeout(timer);
        return taken;
      });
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
    $("join-identity").value = "";
    $("join").hidden = true;
    $("setup-pick").hidden = false;
    refreshNetworks();
    // Back to where they were: the network they picked, or the button for one that is not listed.
    var buttons = $("networks").querySelectorAll("button");
    for (var i = 0; i < buttons.length; i++) {
      if (!chosen.other && buttons[i].getAttribute("data-ssid") === chosen.ssid) { buttons[i].focus(); return; }
    }
    $("other").focus();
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
    var status = $("join-status");
    submit.disabled = true;
    status.textContent = "Connecting...";
    sendCountry()
      .then(function (taken) { return taken ? countryApplied() : null; })
      .then(function () {
        return fetch("/connect", {
          method: "POST",
          headers: { "Content-Type": "application/x-www-form-urlencoded" },
          body: body.toString()
        });
      })
      .then(function (r) {
        if (!r.ok) throw new Error("connect " + r.status);
        $("join-pass").value = "";
        $("join-identity").value = "";
        $("waiting-name").textContent = ssid;
        $("setup-pick").hidden = true;
        $("join").hidden = true;
        $("waiting").hidden = false;
        $("waiting").scrollIntoView();
      })
      .catch(function () {
        err.textContent = "The receiver did not accept that. Check your connection to the setup network and try again.";
      })
      .then(function () {
        status.textContent = "";
        submit.disabled = false;
      });
  }

  // Only the Wi-Fi setup shows here: the readings and links are for later, once the receiver is on a network.
  function initSetup() {
    $("verdict").hidden = true;
    $("status").hidden = true;
    $("setup").hidden = false;
    shared.fillCountries($("setup-country"));
    $("setup-country").addEventListener("change", function () { countryTouched = true; });
    loadCountry();
    pollLive();
    setInterval(pollLive, LIVE_POLL_MS);
    $("other").addEventListener("click", function () { choose("", "wpa", true); });
    $("join").addEventListener("submit", submitJoin);
    $("join-cancel").addEventListener("click", backToList);
    $("join-show").addEventListener("change", function (e) {
      $("join-pass").type = e.target.checked ? "text" : "password";
    });
  }

  // ---- Home network ----

  function initHome() {
    $("status").hidden = false;
    var mapLink = $("map-link");
    mapLink.href = "http://" + location.hostname + ":8100/";
    mapLink.hidden = false;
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
        if (res.list) startList = shared.cleanNetworks(res.list);
        initSetup();
        if (res.list) refreshNetworks();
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
