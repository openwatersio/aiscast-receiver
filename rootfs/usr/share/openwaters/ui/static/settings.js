(function () {
  "use strict";

  var POLL_MS = 10000;
  var REQUEST_TIMEOUT_MS = 5000;
  var MAX_OUTPUTS = 8;

  // ISO 3166-1 alpha-2 codes, sorted by English name.
  var COUNTRIES = [
    ["AF","Afghanistan"], ["AX","Åland Islands"], ["AL","Albania"], ["DZ","Algeria"],
    ["AS","American Samoa"], ["AD","Andorra"], ["AO","Angola"], ["AI","Anguilla"], ["AQ","Antarctica"],
    ["AG","Antigua & Barbuda"], ["AR","Argentina"], ["AM","Armenia"], ["AW","Aruba"], ["AU","Australia"],
    ["AT","Austria"], ["AZ","Azerbaijan"], ["BS","Bahamas"], ["BH","Bahrain"], ["BD","Bangladesh"],
    ["BB","Barbados"], ["BY","Belarus"], ["BE","Belgium"], ["BZ","Belize"], ["BJ","Benin"], ["BM","Bermuda"],
    ["BT","Bhutan"], ["BO","Bolivia"], ["BA","Bosnia & Herzegovina"], ["BW","Botswana"],
    ["BV","Bouvet Island"], ["BR","Brazil"], ["IO","British Indian Ocean Territory"],
    ["VG","British Virgin Islands"], ["BN","Brunei"], ["BG","Bulgaria"], ["BF","Burkina Faso"],
    ["BI","Burundi"], ["KH","Cambodia"], ["CM","Cameroon"], ["CA","Canada"], ["CV","Cape Verde"],
    ["BQ","Caribbean Netherlands"], ["KY","Cayman Islands"], ["CF","Central African Republic"],
    ["TD","Chad"], ["CL","Chile"], ["CN","China"], ["CX","Christmas Island"],
    ["CC","Cocos (Keeling) Islands"], ["CO","Colombia"], ["KM","Comoros"], ["CG","Congo - Brazzaville"],
    ["CD","Congo - Kinshasa"], ["CK","Cook Islands"], ["CR","Costa Rica"], ["CI","Côte d’Ivoire"],
    ["HR","Croatia"], ["CU","Cuba"], ["CW","Curaçao"], ["CY","Cyprus"], ["CZ","Czechia"], ["DK","Denmark"],
    ["DJ","Djibouti"], ["DM","Dominica"], ["DO","Dominican Republic"], ["EC","Ecuador"], ["EG","Egypt"],
    ["SV","El Salvador"], ["GQ","Equatorial Guinea"], ["ER","Eritrea"], ["EE","Estonia"], ["SZ","Eswatini"],
    ["ET","Ethiopia"], ["FK","Falkland Islands"], ["FO","Faroe Islands"], ["FJ","Fiji"], ["FI","Finland"],
    ["FR","France"], ["GF","French Guiana"], ["PF","French Polynesia"],
    ["TF","French Southern and Antarctic Lands"], ["GA","Gabon"], ["GM","Gambia"], ["GE","Georgia"],
    ["DE","Germany"], ["GH","Ghana"], ["GI","Gibraltar"], ["GR","Greece"], ["GL","Greenland"],
    ["GD","Grenada"], ["GP","Guadeloupe"], ["GU","Guam"], ["GT","Guatemala"], ["GG","Guernsey"],
    ["GN","Guinea"], ["GW","Guinea-Bissau"], ["GY","Guyana"], ["HT","Haiti"],
    ["HM","Heard Island & McDonald Islands"], ["HN","Honduras"], ["HK","Hong Kong SAR China"],
    ["HU","Hungary"], ["IS","Iceland"], ["IN","India"], ["ID","Indonesia"], ["IR","Iran"], ["IQ","Iraq"],
    ["IE","Ireland"], ["IM","Isle of Man"], ["IL","Israel"], ["IT","Italy"], ["JM","Jamaica"],
    ["JP","Japan"], ["JE","Jersey"], ["JO","Jordan"], ["KZ","Kazakhstan"], ["KE","Kenya"], ["KI","Kiribati"],
    ["KW","Kuwait"], ["KG","Kyrgyzstan"], ["LA","Laos"], ["LV","Latvia"], ["LB","Lebanon"], ["LS","Lesotho"],
    ["LR","Liberia"], ["LY","Libya"], ["LI","Liechtenstein"], ["LT","Lithuania"], ["LU","Luxembourg"],
    ["MO","Macao SAR China"], ["MG","Madagascar"], ["MW","Malawi"], ["MY","Malaysia"], ["MV","Maldives"],
    ["ML","Mali"], ["MT","Malta"], ["MH","Marshall Islands"], ["MQ","Martinique"], ["MR","Mauritania"],
    ["MU","Mauritius"], ["YT","Mayotte"], ["MX","Mexico"], ["FM","Micronesia"], ["MD","Moldova"],
    ["MC","Monaco"], ["MN","Mongolia"], ["ME","Montenegro"], ["MS","Montserrat"], ["MA","Morocco"],
    ["MZ","Mozambique"], ["MM","Myanmar (Burma)"], ["NA","Namibia"], ["NR","Nauru"], ["NP","Nepal"],
    ["NL","Netherlands"], ["NC","New Caledonia"], ["NZ","New Zealand"], ["NI","Nicaragua"], ["NE","Niger"],
    ["NG","Nigeria"], ["NU","Niue"], ["NF","Norfolk Island"], ["KP","North Korea"], ["MK","North Macedonia"],
    ["MP","Northern Mariana Islands"], ["NO","Norway"], ["OM","Oman"], ["PK","Pakistan"], ["PW","Palau"],
    ["PS","Palestinian Territories"], ["PA","Panama"], ["PG","Papua New Guinea"], ["PY","Paraguay"],
    ["PE","Peru"], ["PH","Philippines"], ["PN","Pitcairn Islands"], ["PL","Poland"], ["PT","Portugal"],
    ["PR","Puerto Rico"], ["QA","Qatar"], ["RE","Réunion"], ["RO","Romania"], ["RU","Russia"],
    ["RW","Rwanda"], ["WS","Samoa"], ["SM","San Marino"], ["ST","São Tomé & Príncipe"],
    ["SA","Saudi Arabia"], ["SN","Senegal"], ["RS","Serbia"], ["SC","Seychelles"], ["SL","Sierra Leone"],
    ["SG","Singapore"], ["SX","Sint Maarten"], ["SK","Slovakia"], ["SI","Slovenia"],
    ["SB","Solomon Islands"], ["SO","Somalia"], ["ZA","South Africa"],
    ["GS","South Georgia & South Sandwich Islands"], ["KR","South Korea"], ["SS","South Sudan"],
    ["ES","Spain"], ["LK","Sri Lanka"], ["BL","St. Barthélemy"],
    ["SH","St. Helena, Ascension & Tristan da Cunha"], ["KN","St. Kitts & Nevis"], ["LC","St. Lucia"],
    ["MF","St. Martin"], ["PM","St. Pierre & Miquelon"], ["VC","St. Vincent & Grenadines"], ["SD","Sudan"],
    ["SR","Suriname"], ["SJ","Svalbard & Jan Mayen"], ["SE","Sweden"], ["CH","Switzerland"], ["SY","Syria"],
    ["TW","Taiwan"], ["TJ","Tajikistan"], ["TZ","Tanzania"], ["TH","Thailand"], ["TL","Timor-Leste"],
    ["TG","Togo"], ["TK","Tokelau"], ["TO","Tonga"], ["TT","Trinidad & Tobago"], ["TN","Tunisia"],
    ["TR","Türkiye"], ["TM","Turkmenistan"], ["TC","Turks & Caicos Islands"], ["TV","Tuvalu"],
    ["UM","U.S. Outlying Islands"], ["VI","U.S. Virgin Islands"], ["UG","Uganda"], ["UA","Ukraine"],
    ["AE","United Arab Emirates"], ["GB","United Kingdom"], ["US","United States"], ["UY","Uruguay"],
    ["UZ","Uzbekistan"], ["VU","Vanuatu"], ["VA","Vatican City"], ["VE","Venezuela"], ["VN","Vietnam"],
    ["WF","Wallis & Futuna"], ["EH","Western Sahara"], ["YE","Yemen"], ["ZM","Zambia"], ["ZW","Zimbabwe"]
  ];

  var $ = function (id) { return document.getElementById(id); };
  // True once the host changes a field, so a poll never overwrites what they are typing.
  var dirty = false;
  // What was last saved, until the device's settings file shows it or reports on the change.
  var pending = null;
  var pendingSince = null;
  var lastData = null;
  var outputSeq = 0;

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

  function fillCountries() {
    var select = $("wifi-country");
    COUNTRIES.forEach(function (c) {
      var opt = el("option", c[1] + " (" + c[0] + ")");
      opt.value = c[0];
      select.appendChild(opt);
    });
  }

  function setCountry(code) {
    var select = $("wifi-country");
    // A code the list does not know is kept as its own choice, so saving does not quietly drop it.
    if (code && !select.querySelector('option[value="' + code.replace(/[^A-Za-z]/g, "") + '"]')) {
      var opt = el("option", code);
      opt.value = code;
      select.appendChild(opt);
    }
    select.value = code;
  }

  function showGainValue() {
    $("gain-value-field").hidden = $("gain-mode").value !== "set";
  }

  function addOutput(o) {
    var n = ++outputSeq;
    var li = el("li", null, "output");
    var fs = el("fieldset");
    fs.appendChild(el("legend", "Place to send data"));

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

    var remove = el("button", "Remove this place");
    remove.type = "button";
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

  function updateAddButton() {
    var full = $("outputs").children.length >= MAX_OUTPUTS;
    $("add-output").disabled = full;
    $("add-output").textContent = full ? "At most " + MAX_OUTPUTS + " places" : "Add a place";
  }

  function fillForm(s) {
    $("name").value = s.name;
    setCountry(s.wifi_country);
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
      if (!h) fail("Enter a host name or address for place " + (i + 1) + ", or remove it.", host);
      if (!/^\d+$/.test(portText) || port < 1 || port > 65535) fail("Enter a port from 1 to 65535 for place " + (i + 1) + ".", portEl);
      outputs.push({ type: rows[i].querySelector(".out-type").value, host: h, port: port });
    }

    return {
      name: name,
      wifi_country: $("wifi-country").value,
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

  function poll(first) {
    var url = "/static/settings.json?t=" + Date.now();
    var opts = { cache: "no-store" };
    if (typeof AbortController === "function") {
      var ctl = new AbortController();
      opts.signal = ctl.signal;
      setTimeout(function () { ctl.abort(); }, REQUEST_TIMEOUT_MS);
    }
    return fetch(url, opts)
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

  // ---- Start ----

  fillCountries();
  $("gain-mode").addEventListener("change", showGainValue);
  $("settings").addEventListener("input", function () { dirty = true; });
  $("settings").addEventListener("change", function () { dirty = true; });
  $("settings").addEventListener("submit", save);
  $("add-output").addEventListener("click", function () {
    if ($("outputs").children.length >= MAX_OUTPUTS) return;
    dirty = true;
    addOutput({ type: "udp", host: "", port: "" }).focus();
  });

  poll(true).then(function () {
    setInterval(function () { poll(false); }, POLL_MS);
  });
})();
