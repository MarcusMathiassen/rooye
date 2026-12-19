(() => {
  // Exact port of RooyeCore's ComfortPreset, ColorTemperature, HardwareDisplayLUT, and SoftPointerSmoother
  const PRESETS = {
    allDay: {
      blueLight: 0.36,
      matte: 0.50,
      glare: 0.24,
      edgeBlur: 0.38,
      vignette: 0.34,
    },
    daylight: {
      blueLight: 0.20,
      matte: 0.36,
      glare: 0.14,
      edgeBlur: 0.26,
      vignette: 0.22,
    },
    evening: {
      blueLight: 0.62,
      matte: 0.65,
      glare: 0.34,
      edgeBlur: 0.50,
      vignette: 0.46,
    },
    nightOwl: {
      blueLight: 0.84,
      matte: 0.78,
      glare: 0.48,
      edgeBlur: 0.60,
      vignette: 0.58,
    },
  };

  const state = {
    enabled: true,
    followPointer: true,
    preset: "allDay",
    ...PRESETS.allDay,
  };

  // DOM refs
  const root = document.documentElement;
  const body = document.body;
  const funcR = document.getElementById("lut-r");
  const funcG = document.getElementById("lut-g");
  const funcB = document.getElementById("lut-b");

  const dock = document.getElementById("live-dock");
  const powerToggle = document.getElementById("ctrl-power");
  const followToggle = document.getElementById("ctrl-follow");
  const collapseBtn = document.getElementById("ctrl-collapse");
  const titleBtn = document.getElementById("ctrl-title");
  const statusKelvin = document.getElementById("dock-kelvin");
  const presetBtns = Array.from(document.querySelectorAll("[data-preset]"));

  const sliders = {
    blueLight: document.getElementById("ctrl-blue"),
    matte: document.getElementById("ctrl-matte"),
    edgeBlur: document.getElementById("ctrl-blur"),
    vignette: document.getElementById("ctrl-vignette"),
  };
  const outputs = {
    blueLight: document.getElementById("out-blue"),
    matte: document.getElementById("out-matte"),
    edgeBlur: document.getElementById("out-blur"),
    vignette: document.getElementById("out-vignette"),
  };

  const breakBtn = document.getElementById("ctrl-break");
  const breakVeil = document.getElementById("break-veil");
  const breakCount = document.getElementById("break-count");
  const breakSkip = document.getElementById("break-skip");

  function clamp(v, lo = 0, hi = 1) {
    return Math.min(Math.max(v, lo), hi);
  }

  function approxKelvin(blueLight) {
    const k = 6500 - 4600 * Math.pow(clamp(blueLight), 0.9);
    return Math.round(k / 50) * 50;
  }

  // Exact match to RooyeCore ColorTemperature.channelMultipliers
  function channelMultipliers(blueLight, glare, melanopic) {
    const warm = clamp(blueLight);
    const g = clamp(glare);
    const m = clamp(melanopic);
    const rTemp = 1.0 - 0.02 * Math.pow(warm, 1.8);
    const gTemp = 1.0 - (0.34 + 0.11 * m) * Math.pow(warm, 1.25);
    const bTemp = 1.0 - Math.min(0.88, (0.78 + 0.08 * m) * Math.pow(warm, 0.92));
    const gain = 1.0 - g * 0.24;
    return {
      r: Math.max(rTemp * gain, 0.15),
      g: Math.max(gTemp * gain, 0.10),
      b: Math.max(bTemp * gain, 0.05),
    };
  }

  // Exact match to RooyeCore Matte Paper cubic Bézier highlight roll-off
  function evalMatteBezier(strength, t) {
    const s = clamp(strength);
    const y0 = 0;
    const y1 = 1 / 3;
    const y2 = 2 / 3 - 0.015 * s;
    const y3 = 1 - 0.14 * s;
    const u = clamp(t);
    const inv = 1 - u;
    return (
      inv * inv * inv * y0 +
      3 * inv * inv * u * y1 +
      3 * inv * u * u * y2 +
      u * u * u * y3
    );
  }

  function updateLUT() {
    const melanopic = clamp((state.blueLight - 0.15) / 0.75);
    const mult = channelMultipliers(state.blueLight, state.glare, melanopic);
    const samples = 65;
    const rVals = [];
    const gVals = [];
    const bVals = [];

    for (let i = 0; i < samples; i++) {
      const x = i / (samples - 1);
      const y = state.matte > 0.005 ? evalMatteBezier(state.matte, x) : x;
      rVals.push(clamp(y * mult.r).toFixed(4));
      gVals.push(clamp(y * mult.g).toFixed(4));
      bVals.push(clamp(y * mult.b).toFixed(4));
    }

    funcR.setAttribute("tableValues", rVals.join(" "));
    funcG.setAttribute("tableValues", gVals.join(" "));
    funcB.setAttribute("tableValues", bVals.join(" "));
  }

  function syncVisuals() {
    body.classList.toggle("rooye-off", !state.enabled);

    if (state.enabled) {
      updateLUT();
    }

    // Edge blur & vignette CSS vars (exact scaling as macOS app)
    const blurPx = (clamp(state.edgeBlur) * 5.2).toFixed(2);
    const vigOpacity = (clamp(state.vignette) * 0.62).toFixed(3);
    root.style.setProperty("--edge-blur", `${blurPx}px`);
    root.style.setProperty("--vignette", vigOpacity);

    // Sync UI controls
    const kelvin = approxKelvin(state.blueLight);
    statusKelvin.textContent = state.enabled ? `${kelvin}K` : "Off";
    powerToggle.checked = state.enabled;
    followToggle.checked = state.followPointer;

    sliders.blueLight.value = Math.round(state.blueLight * 100);
    sliders.matte.value = Math.round(state.matte * 100);
    sliders.edgeBlur.value = Math.round(state.edgeBlur * 100);
    sliders.vignette.value = Math.round(state.vignette * 100);

    outputs.blueLight.textContent = `${Math.round(state.blueLight * 100)}% · ${kelvin}K`;
    outputs.matte.textContent = `${Math.round(state.matte * 100)}%`;
    outputs.edgeBlur.textContent = `${Math.round(state.edgeBlur * 100)}%`;
    outputs.vignette.textContent = `${Math.round(state.vignette * 100)}%`;

    presetBtns.forEach((btn) => {
      btn.classList.toggle("active", state.enabled && btn.dataset.preset === state.preset);
    });
  }

  // Exact port of SoftPointerSmoother (followInfluence = 0.56, timeConstant = 0.165s, auto-sleeps when settled)
  const FOLLOW_INFLUENCE = 0.56;
  const TIME_CONSTANT = 0.165;
  let currentX = 0; // normalized [-1, 1]
  let currentY = 0;
  let targetRawX = null;
  let targetRawY = null;
  let rafId = null;
  let lastTs = 0;

  function applyFocusVars() {
    const fx = (50 + currentX * 50).toFixed(2);
    const fy = (50 + currentY * 50).toFixed(2);
    root.style.setProperty("--fx", `${fx}%`);
    root.style.setProperty("--fy", `${fy}%`);
  }

  function stepPointer(ts) {
    const dt = lastTs ? Math.min(Math.max((ts - lastTs) / 1000, 0.001), 0.1) : 1 / 60;
    lastTs = ts;

    const goalX = state.followPointer && targetRawX !== null ? clamp(targetRawX, -1, 1) * FOLLOW_INFLUENCE : 0;
    const goalY = state.followPointer && targetRawY !== null ? clamp(targetRawY, -1, 1) * FOLLOW_INFLUENCE : 0;

    const dx = goalX - currentX;
    const dy = goalY - currentY;

    if (dx * dx + dy * dy < 0.000001) {
      currentX = goalX;
      currentY = goalY;
      applyFocusVars();
      rafId = null;
      lastTs = 0;
      return;
    }

    const alpha = 1 - Math.exp(-dt / TIME_CONSTANT);
    currentX += dx * alpha;
    currentY += dy * alpha;
    applyFocusVars();
    rafId = requestAnimationFrame(stepPointer);
  }

  function wakePointer() {
    if (!rafId) {
      lastTs = 0;
      rafId = requestAnimationFrame(stepPointer);
    }
  }

  window.addEventListener("pointermove", (e) => {
    if (!state.followPointer || !state.enabled) return;
    const w = window.innerWidth || 1;
    const h = window.innerHeight || 1;
    targetRawX = (e.clientX / w) * 2 - 1;
    targetRawY = (e.clientY / h) * 2 - 1;
    wakePointer();
  }, { passive: true });

  document.addEventListener("pointerleave", () => {
    targetRawX = null;
    targetRawY = null;
    wakePointer();
  });

  // Wire controls
  powerToggle.addEventListener("change", () => {
    state.enabled = powerToggle.checked;
    syncVisuals();
  });

  followToggle.addEventListener("change", () => {
    state.followPointer = followToggle.checked;
    if (!state.followPointer) {
      targetRawX = null;
      targetRawY = null;
      wakePointer();
    }
    syncVisuals();
  });

  const toggleCollapse = () => {
    dock.classList.toggle("collapsed");
    collapseBtn.textContent = dock.classList.contains("collapsed") ? "+" : "−";
  };
  collapseBtn.addEventListener("click", toggleCollapse);
  titleBtn.addEventListener("click", toggleCollapse);

  presetBtns.forEach((btn) => {
    btn.addEventListener("click", () => {
      const key = btn.dataset.preset;
      const preset = PRESETS[key];
      if (!preset) return;
      Object.assign(state, preset);
      state.preset = key;
      state.enabled = true;
      syncVisuals();
    });
  });

  Object.entries(sliders).forEach(([key, input]) => {
    input.addEventListener("input", () => {
      state[key] = Number(input.value) / 100;
      if (key === "blueLight") {
        state.glare = clamp(state.blueLight * 0.55 + 0.04, 0.08, 0.5);
      }
      state.preset = "custom";
      if (!state.enabled) state.enabled = true;
      syncVisuals();
    });
  });

  // Live 20-20-20 break preview
  let breakTimer = null;
  let breakRemaining = 20;

  function endBreak() {
    if (breakTimer) {
      clearInterval(breakTimer);
      breakTimer = null;
    }
    breakVeil.classList.remove("active");
  }

  breakBtn.addEventListener("click", () => {
    endBreak();
    breakRemaining = 20;
    breakCount.textContent = String(breakRemaining);
    breakVeil.classList.add("active");
    breakTimer = setInterval(() => {
      breakRemaining -= 1;
      if (breakRemaining <= 0) {
        endBreak();
      } else {
        breakCount.textContent = String(breakRemaining);
      }
    }, 1000);
  });

  breakSkip.addEventListener("click", endBreak);
  breakVeil.addEventListener("click", (e) => {
    if (e.target === breakVeil) endBreak();
  });

  // Start collapsed on small mobile screens so it doesn't crowd the viewport
  if (window.innerWidth <= 720) {
    dock.classList.add("collapsed");
    collapseBtn.textContent = "+";
  }

  applyFocusVars();
  syncVisuals();
})();
