// Shared by the status page and the settings page, so the country list and the list of Wi-Fi networks look and work the same on both.
(function () {
  "use strict";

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

  function el(tag, text, cls) {
    var node = document.createElement(tag);
    if (text != null) node.textContent = text;
    if (cls) node.className = cls;
    return node;
  }

  function fillCountries(select) {
    COUNTRIES.forEach(function (c) {
      var opt = el("option", c[1] + " (" + c[0] + ")");
      opt.value = c[0];
      select.appendChild(opt);
    });
  }

  function setCountry(select, code) {
    code = typeof code === "string" ? code : "";
    // A code the list does not know is kept as its own choice, so saving does not quietly drop it.
    if (code && !select.querySelector('option[value="' + code.replace(/[^A-Za-z]/g, "") + '"]')) {
      var opt = el("option", code);
      opt.value = code;
      select.appendChild(opt);
    }
    select.value = code;
  }

  // Each network once, with a known kind of security. Lists can repeat a name that several access points share.
  function cleanNetworks(list) {
    var seen = {};
    var out = [];
    (Array.isArray(list) ? list : []).forEach(function (n) {
      if (!n || typeof n.ssid !== "string" || !n.ssid || seen["#" + n.ssid]) return;
      seen["#" + n.ssid] = true;
      var security = n.security === "none" || n.security === "enterprise" ? n.security : "wpa";
      out.push({ ssid: n.ssid, security: security });
    });
    return out;
  }

  // Draws the networks as buttons and returns how many there are. onChoose gets the network's name and security. current is the name of the network the receiver is on, if any.
  function drawNetworks(ul, list, onChoose, current) {
    var active = document.activeElement;
    var focused = active && ul.contains(active) ? active.getAttribute("data-ssid") : null;
    ul.textContent = "";
    list.forEach(function (n) {
      var btn = el("button");
      btn.type = "button";
      btn.setAttribute("data-ssid", n.ssid);
      var name = el("span", null, "name");
      if (current && n.ssid === current) {
        var check = el("span", null, "now");
        // Static icon markup only; no data is ever interpolated into it. The words are for screen readers.
        check.innerHTML = '<svg width="1em" height="1em" viewBox="0 0 16 16" aria-hidden="true" fill="currentColor"><path d="M13.78 3.97a.75.75 0 0 1 0 1.06l-7 7a.75.75 0 0 1-1.06 0l-3.5-3.5a.75.75 0 1 1 1.06-1.06L6.25 10.44l6.47-6.47a.75.75 0 0 1 1.06 0z"/></svg>';
        check.appendChild(el("span", "Connected now: ", "sr-only"));
        name.appendChild(check);
      }
      name.appendChild(document.createTextNode(n.ssid));
      btn.appendChild(name);
      if (n.security !== "none") {
        var lock = el("span", null, "lock");
        // Static icon markup only; no data is ever interpolated into it.
        lock.innerHTML = '<svg width="16" height="16" viewBox="0 0 16 16" aria-hidden="true" fill="currentColor"><path d="M8 1a3.5 3.5 0 0 0-3.5 3.5V6H4a1 1 0 0 0-1 1v7a1 1 0 0 0 1 1h8a1 1 0 0 0 1-1V7a1 1 0 0 0-1-1h-.5V4.5A3.5 3.5 0 0 0 8 1zm-2 3.5a2 2 0 1 1 4 0V6H6z"/></svg>';
        lock.appendChild(document.createTextNode(n.security === "enterprise" ? "Work or school" : "Password"));
        btn.appendChild(lock);
      } else {
        btn.appendChild(el("span", "Open", "lock"));
      }
      btn.addEventListener("click", function () { onChoose(n.ssid, n.security); });
      var li = el("li");
      li.appendChild(btn);
      ul.appendChild(li);
      // Someone moving through the list with a keyboard or screen reader stays on the same network when it is redrawn.
      if (focused === n.ssid) btn.focus();
    });
    return list.length;
  }

  window.OpenWaters = {
    fillCountries: fillCountries,
    setCountry: setCountry,
    cleanNetworks: cleanNetworks,
    drawNetworks: drawNetworks
  };
})();
