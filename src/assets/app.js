(function () {
  "use strict";

  function fmtUSD(n) {
    if (!isFinite(n) || n <= 0) return "$0.00";
    if (n < 0.01) return "$" + n.toFixed(4);
    if (n < 10) return "$" + n.toFixed(2);
    return "$" + n.toLocaleString("en-US", { minimumFractionDigits: 2, maximumFractionDigits: 2 });
  }

  function fmtPerM(n) {
    if (!isFinite(n) || n <= 0) return "FREE";
    if (n < 0.1) return "$" + n.toFixed(3);
    return "$" + n.toFixed(2);
  }

  function fmtCtx(n) {
    if (!n) return "—";
    if (n >= 1000000) return (n / 1000000).toFixed(1).replace(/\.0$/, "") + "M";
    return Math.round(n / 1000) + "K";
  }

  function calcMonthlyCost(model, reqPerDay, inTokens, outTokens) {
    var monthlyIn = reqPerDay * 30 * inTokens;
    var monthlyOut = reqPerDay * 30 * outTokens;
    return (monthlyIn / 1e6) * model.prompt_per_m + (monthlyOut / 1e6) * model.completion_per_m;
  }

  // 1. Live Interactive Model Table (Homepage & Provider Pages)
  function initTable() {
    var tableBody = document.getElementById("models-tbody");
    if (!tableBody || !window.APIPENNY_MODELS) return;

    var models = window.APIPENNY_MODELS.slice();
    var searchEl = document.getElementById("search-input");
    var providerEl = document.getElementById("provider-filter");
    var sortEl = document.getElementById("sort-select");
    var freeBtn = document.getElementById("filter-free");
    var visionBtn = document.getElementById("filter-vision");
    var countEl = document.getElementById("visible-count");
    var footerEl = document.getElementById("table-footer");
    var basePath = document.body.getAttribute("data-root") || "./";

    var freeOnly = false;
    var visionOnly = false;
    var INITIAL_LIMIT = 15;
    var STEP_LIMIT = 25;
    var displayLimit = INITIAL_LIMIT;

    function resetAndRender() {
      displayLimit = INITIAL_LIMIT;
      render();
    }

    function render() {
      var q = (searchEl ? searchEl.value : "").trim().toLowerCase();
      var prov = providerEl ? providerEl.value : "all";
      var sortKey = sortEl ? sortEl.value : "blended_asc";

      var filtered = models.filter(function (m) {
        if (freeOnly && !m.is_free) return false;
        if (visionOnly && !m.has_vision) return false;
        if (prov !== "all" && m.provider !== prov) return false;
        if (q) {
          var hay = (m.name + " " + m.id + " " + m.provider).toLowerCase();
          if (hay.indexOf(q) === -1) return false;
        }
        return true;
      });

      filtered.sort(function (a, b) {
        switch (sortKey) {
          case "blended_asc":
            return a.blended_per_m - b.blended_per_m;
          case "blended_desc":
            return b.blended_per_m - a.blended_per_m;
          case "input_asc":
            return a.prompt_per_m - b.prompt_per_m;
          case "output_asc":
            return a.completion_per_m - b.completion_per_m;
          case "context_desc":
            return (b.context_length || 0) - (a.context_length || 0);
          case "newest":
            return (b.created || 0) - (a.created || 0);
          default:
            return a.blended_per_m - b.blended_per_m;
        }
      });

      var visible = filtered.slice(0, displayLimit);

      if (countEl) {
        countEl.textContent = "Showing " + visible.length + " of " + filtered.length + " models";
      }

      if (!filtered.length) {
        tableBody.innerHTML = '<tr><td colspan="6" class="muted" style="text-align:center;padding:24px;">No models match those filters.</td></tr>';
        if (footerEl) footerEl.innerHTML = "";
        return;
      }

      var html = visible.map(function (m) {
        var badges = "";
        if (m.is_free) badges += ' <span class="pill pill-free">FREE</span>';
        if (m.has_vision) badges += ' <span class="pill pill-vision">Vision</span>';
        return (
          "<tr>" +
          '<td class="model-cell"><a class="model-name" href="' + basePath + "models/" + m.slug + '/index.html">' + escapeHtml(m.name) + badges + "</a>" +
          '<span class="model-id">' + escapeHtml(m.id) + "</span></td>" +
          '<td><a class="pill pill-provider" href="' + basePath + "providers/" + m.provider_slug + '/index.html">' + escapeHtml(m.provider) + "</a></td>" +
          '<td class="mono">' + fmtPerM(m.prompt_per_m) + "</td>" +
          '<td class="mono">' + fmtPerM(m.completion_per_m) + "</td>" +
          '<td class="mono">' + fmtPerM(m.blended_per_m) + "</td>" +
          '<td class="mono">' + fmtCtx(m.context_length) + "</td>" +
          "</tr>"
        );
      }).join("");

      tableBody.innerHTML = html;

      if (footerEl) {
        var remaining = filtered.length - visible.length;
        if (remaining > 0) {
          var nextStep = Math.min(STEP_LIMIT, remaining);
          footerEl.innerHTML =
            '<span class="muted">Showing ' + visible.length + " of " + filtered.length + " matching models</span>" +
            '<div class="table-footer-actions">' +
            '<button id="btn-show-more" class="btn btn-primary" type="button">Show ' + nextStep + " More</button>" +
            '<button id="btn-show-all" class="btn btn-ghost" type="button">Show All (' + filtered.length + ")</button>" +
            "</div>";
          document.getElementById("btn-show-more").addEventListener("click", function () {
            displayLimit += STEP_LIMIT;
            render();
          });
          document.getElementById("btn-show-all").addEventListener("click", function () {
            displayLimit = filtered.length;
            render();
          });
        } else if (filtered.length > INITIAL_LIMIT) {
          footerEl.innerHTML =
            '<span class="muted">Showing all ' + filtered.length + " models</span>" +
            '<div class="table-footer-actions">' +
            '<button id="btn-collapse" class="btn btn-ghost" type="button">Show Less</button>' +
            "</div>";
          document.getElementById("btn-collapse").addEventListener("click", function () {
            displayLimit = INITIAL_LIMIT;
            render();
          });
        } else {
          footerEl.innerHTML = "";
        }
      }
    }

    if (searchEl) searchEl.addEventListener("input", resetAndRender);
    if (providerEl) providerEl.addEventListener("change", resetAndRender);
    if (sortEl) sortEl.addEventListener("change", resetAndRender);
    if (freeBtn) {
      freeBtn.addEventListener("click", function () {
        freeOnly = !freeOnly;
        freeBtn.classList.toggle("active", freeOnly);
        resetAndRender();
      });
    }
    if (visionBtn) {
      visionBtn.addEventListener("click", function () {
        visionOnly = !visionOnly;
        visionBtn.classList.toggle("active", visionOnly);
        resetAndRender();
      });
    }

    render();
  }

  // 2. Interactive Multi-Model Cost Calculator
  function initCalculator() {
    var calcRoot = document.getElementById("token-calculator");
    if (!calcRoot || !window.APIPENNY_MODELS) return;

    var models = window.APIPENNY_MODELS;
    var modelAEl = document.getElementById("calc-model-a");
    var modelBEl = document.getElementById("calc-model-b");
    var reqEl = document.getElementById("calc-req");
    var inEl = document.getElementById("calc-in");
    var outEl = document.getElementById("calc-out");
    var outDaily = document.getElementById("res-daily");
    var outMonthly = document.getElementById("res-monthly");
    var outAnnual = document.getElementById("res-annual");
    var outSavings = document.getElementById("res-savings");
    var outSavingsSub = document.getElementById("res-savings-sub");
    var exportBtn = document.getElementById("calc-export-csv");

    function populate(select, defaultId) {
      if (!select) return;
      var sorted = models.slice().sort(function (a, b) {
        return a.name.localeCompare(b.name);
      });
      select.innerHTML = sorted.map(function (m) {
        return '<option value="' + escapeHtml(m.id) + '">' + escapeHtml(m.name) + " (" + fmtPerM(m.prompt_per_m) + " / " + fmtPerM(m.completion_per_m) + ")</option>";
      }).join("");
      var found = sorted.find(function (m) { return m.id === defaultId; });
      if (found) select.value = found.id;
    }

    if (modelAEl && !modelAEl.options.length) populate(modelAEl, "openai/gpt-4o");
    if (modelBEl && !modelBEl.options.length) populate(modelBEl, "google/gemini-2.5-flash");

    function update() {
      var req = Math.max(1, Number(reqEl.value) || 0);
      var inTok = Math.max(0, Number(inEl.value) || 0);
      var outTok = Math.max(0, Number(outEl.value) || 0);

      var mA = models.find(function (m) { return m.id === modelAEl.value; }) || models[0];
      var mB = modelBEl ? models.find(function (m) { return m.id === modelBEl.value; }) : null;

      var monthlyA = calcMonthlyCost(mA, req, inTok, outTok);
      if (outDaily) outDaily.textContent = fmtUSD(monthlyA / 30);
      if (outMonthly) outMonthly.textContent = fmtUSD(monthlyA);
      if (outAnnual) outAnnual.textContent = fmtUSD(monthlyA * 12);

      if (mB && outSavings) {
        var monthlyB = calcMonthlyCost(mB, req, inTok, outTok);
        var diff = monthlyA - monthlyB;
        if (Math.abs(diff) < 0.0001) {
          outSavings.textContent = "$0.00 / mo";
          if (outSavingsSub) outSavingsSub.textContent = "Same estimated monthly cost";
        } else if (diff > 0) {
          var pct = monthlyA > 0 ? Math.round((diff / monthlyA) * 100) : 0;
          outSavings.textContent = "Save " + fmtUSD(diff) + "/mo";
          if (outSavingsSub) outSavingsSub.textContent = mB.name + " is " + pct + "% cheaper (" + fmtUSD(monthlyB) + "/mo)";
        } else {
          outSavings.textContent = "+" + fmtUSD(Math.abs(diff)) + "/mo";
          if (outSavingsSub) outSavingsSub.textContent = mA.name + " is cheaper than " + mB.name + " (" + fmtUSD(monthlyB) + "/mo)";
        }
      }
    }

    [modelAEl, modelBEl, reqEl, inEl, outEl].forEach(function (el) {
      if (el) el.addEventListener("input", update);
      if (el) el.addEventListener("change", update);
    });

    document.querySelectorAll("[data-preset]").forEach(function (btn) {
      btn.addEventListener("click", function () {
        var parts = btn.getAttribute("data-preset").split(",");
        if (reqEl) reqEl.value = parts[0];
        if (inEl) inEl.value = parts[1];
        if (outEl) outEl.value = parts[2];
        update();
      });
    });

    if (exportBtn) {
      exportBtn.addEventListener("click", function () {
        var req = Math.max(1, Number(reqEl.value) || 0);
        var inTok = Math.max(0, Number(inEl.value) || 0);
        var outTok = Math.max(0, Number(outEl.value) || 0);
        var rows = ["Model,Provider,Input_per_1M_USD,Output_per_1M_USD,Est_Monthly_USD,Est_Annual_USD"];
        models.slice().sort(function (a, b) {
          return calcMonthlyCost(a, req, inTok, outTok) - calcMonthlyCost(b, req, inTok, outTok);
        }).forEach(function (m) {
          var mo = calcMonthlyCost(m, req, inTok, outTok);
          rows.push('"' + m.name.replace(/"/g, '""') + '","' + m.provider + '",' + m.prompt_per_m + "," + m.completion_per_m + "," + mo.toFixed(4) + "," + (mo * 12).toFixed(4));
        });
        var blob = new Blob([rows.join("\n")], { type: "text/csv;charset=utf-8;" });
        var url = URL.createObjectURL(blob);
        var a = document.createElement("a");
        a.href = url;
        a.download = "apipenny-cost-comparison.csv";
        a.click();
        URL.revokeObjectURL(url);
      });
    }

    update();
  }

  // 3. Single-Model Quick Estimator (Individual Model Pages)
  function initSingleModelCalc() {
    var box = document.getElementById("single-model-calc");
    if (!box) return;
    var pIn = Number(box.getAttribute("data-in")) || 0;
    var pOut = Number(box.getAttribute("data-out")) || 0;
    var reqEl = document.getElementById("sm-req");
    var inEl = document.getElementById("sm-in");
    var outEl = document.getElementById("sm-out");
    var moEl = document.getElementById("sm-monthly");
    var yrEl = document.getElementById("sm-annual");

    function update() {
      var req = Math.max(1, Number(reqEl.value) || 0);
      var inTok = Math.max(0, Number(inEl.value) || 0);
      var outTok = Math.max(0, Number(outEl.value) || 0);
      var mo = ((req * 30 * inTok) / 1e6) * pIn + ((req * 30 * outTok) / 1e6) * pOut;
      moEl.textContent = fmtUSD(mo);
      yrEl.textContent = fmtUSD(mo * 12);
    }

    [reqEl, inEl, outEl].forEach(function (el) {
      if (el) el.addEventListener("input", update);
    });
    update();
  }

  function escapeHtml(str) {
    return String(str)
      .replace(/&/g, "&amp;")
      .replace(/</g, "&lt;")
      .replace(/>/g, "&gt;")
      .replace(/"/g, "&quot;");
  }

  document.addEventListener("DOMContentLoaded", function () {
    initTable();
    initCalculator();
    initSingleModelCalc();
  });
})();
