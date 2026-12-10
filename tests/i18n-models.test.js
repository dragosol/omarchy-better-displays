const assert = require("node:assert/strict")
const fs = require("node:fs")
const path = require("node:path")
const vm = require("node:vm")

const I18n = require("../I18n.js")
const Model = require("../Model.js")
const Topology = require("../TopologyModel.js")

const studioContext = {}
vm.runInNewContext(fs.readFileSync(path.join(__dirname, "../StudioModel.js"), "utf8"), studioContext)

const allowedPrefixes = ["model.", "topology.", "studio.", "memory.", "profile.match.", "events."]
const fullCatalog = JSON.parse(
  fs.readFileSync(path.join(__dirname, "../i18n/en.json"), "utf8")
)
const catalog = {}
for (const key of Object.keys(fullCatalog)) {
  if (allowedPrefixes.some(p => key.startsWith(p))) catalog[key] = fullCatalog[key]
}

// Validate catalog schema and key namespaces.
const keys = Object.keys(catalog)
assert.ok(keys.length > 0, "JS model keys in i18n/en.json must not be empty")
const allowedPluralKeys = new Set(["zero", "one", "two", "few", "many", "other"])
for (const key of keys) {
  assert.match(key, /^[a-z][A-Za-z0-9_.]*$/, `invalid key format: ${key}`)
  assert.ok(allowedPrefixes.some(p => key.startsWith(p)), `key outside js-i18n namespaces: ${key}`)
  const val = catalog[key]
  if (typeof val === "string") {
    assert.ok(val.length > 0, `empty string for ${key}`)
  } else {
    assert.equal(typeof val, "object")
    assert.ok(typeof val.other === "string" && val.other.length > 0, `missing .other for ${key}`)
    for (const pk of Object.keys(val)) {
      assert.ok(allowedPluralKeys.has(pk), `invalid plural category ${pk} on ${key}`)
      assert.ok(typeof val[pk] === "string" && val[pk].length > 0, `empty plural value ${pk} on ${key}`)
    }
  }
}

// Verify code <-> catalog key parity across Model.js, TopologyModel.js, StudioModel.js.
const referencedKeys = new Set()
for (const file of ["Model.js", "TopologyModel.js", "StudioModel.js"]) {
  const src = fs.readFileSync(path.join(__dirname, "..", file), "utf8")
  for (const m of src.matchAll(/\btrn?\(\s*i18n\s*,\s*"([^"]+)"/g)) {
    referencedKeys.add(m[1])
  }
}
for (const key of referencedKeys) {
  assert.ok(key in catalog, `code references missing js.json key: ${key}`)
}
for (const key of keys) {
  assert.ok(referencedKeys.has(key), `unused key in js.json: ${key}`)
}

// Build a fake Turkish-like translator using I18n.createTranslator + comma decimals.
const trCatalog = {
  "model.display.built_in": "Dahili Ekran",
  "model.brightness.sun_blast": "Güneş patlaması",
  "model.resolution.recommended": "%1 × %2 (Önerilen)",
  "model.resolution.native_edid": "%1 × %2  · yerel  · EDID'den",
  "model.confirm.moved": "Bu ekranların bağlantıları değişti.",
  "model.insight.native_up_to": "%1 × %2 · en fazla %3",
  "model.insight.better_refresh_title": "Daha yüksek yenileme hızı kullanılabilir",
  "model.insight.better_refresh_detail": "Sürücü yerel çözünürlükte %1 sunuyor; şu an %2 kullanılıyor.",
  "topology.validate.overlap": "%1 ve %2 çakışıyor",
  "topology.validate.keep_one_active": "en az bir ekran etkin kalmalı",
  "topology.transport.internal": "Dahili",
  "topology.duplicate.common_mode": "Yineleme %1 × %2 @ %3 Hz kullanıyor.",
  "topology.duplicate.common_mode_changes": {
    "one": "Yineleme %1 × %2 @ %3 Hz kullanıyor; %4 ekran modu değişir.",
    "other": "Yineleme %1 × %2 @ %3 Hz kullanıyor; %4 ekran modu değişir."
  },
  "topology.constraint.mode_adjusted": "Dizgici %1 üzerinde farklı bir mod kullandı.",
  "studio.health.disabled": "%1. Ekran devre dışı (bu kasıtlı olabilir).",
  "studio.health.overlap": "Bağımsız ekran alanları çakışıyor.",
  "studio.health.ok": "Geçerli anlık görüntüde sorun algılanmadı.",
  "studio.recommend.extend_summary": "Tüm ekranları yan yana etkinleştir."
}

function turkishFormatNumber(value, decimals) {
  const n = Number(value)
  if (!isFinite(n)) return String(value)
  const raw = decimals !== undefined ? n.toFixed(decimals) : String(n)
  return raw.replace(".", ",")
}

const fakeStrings = {
  t(key, fallback) {
    return Object.prototype.hasOwnProperty.call(trCatalog, key) ? trCatalog[key] : (fallback !== undefined ? fallback : key)
  },
  tn(key, count, fallback) {
    const entry = trCatalog[key]
    if (entry && typeof entry === "object") {
      return count === 1 && entry.one ? entry.one : entry.other
    }
    return fallback !== undefined ? fallback : key
  }
}

const trI18n = I18n.createTranslator(fakeStrings, turkishFormatNumber)

// Test Model.js with translator and without translator.
assert.equal(Model.displayLabel({ name: "eDP-1" }), "Built-in Display")
assert.equal(Model.displayLabel({ name: "eDP-1" }, trI18n), "Dahili Ekran")

assert.equal(Model.brightnessName(98), "Sun blast")
assert.equal(Model.brightnessName(98, trI18n), "Güneş patlaması")

assert.equal(Model.refreshLabel(59.94, [59.94, 60]), "59.94 Hz")
assert.equal(Model.refreshLabel(59.94, [59.94, 60], trI18n), "59,94 Hz")
assert.equal(Model.formatMode(1920, 1080, 59.94, trI18n), "1920 × 1080 @ 60 Hz")
const trRates = Model.refreshChoices(["1920x1080@60.00Hz", "1920x1080@59.94Hz"], [], 1920, 1080, trI18n)
assert.deepEqual(trRates.map(r => r.label), ["60 Hz", "59,94 Hz"])

const res = Model.availableResolutions(["1920x1080@60.00Hz"], "1920x1080", trI18n)
assert.equal(res[0].label, "1920 × 1080 (Önerilen)")

const choices = Model.resolutionChoices(
  ["3440x1440@99.98Hz"], [], { width: 3440, height: 1440, refreshRate: 99.98 }, "", trI18n
)
assert.equal(choices[0].label, "3440 × 1440  · yerel  · EDID'den")

const fitted = Model.fitDisplayLayout([
  { name: "eDP-1", enabled: true, x: 0, y: 0, width: 2880, height: 1800, scale: 1.5, transform: 0 }
], 320, 160, 10, 0.8, trI18n)
assert.equal(fitted.items[0].label, "Dahili Ekran")
assert.equal(fitted.items[0].modeLabel, "2880 × 1800 · 1,5x")

assert.equal(Model.displayConfirmationPolicy({ status: "moved", profileId: "p1" }, trI18n).message,
  "Bu ekranların bağlantıları değişti.")

const insight = Model.modeInsight({
  width: 3440, height: 1440, refreshRate: 59.97,
  advertisedModes: ["3440x1440@143.97Hz", "3440x1440@59.97Hz"],
  availableModes: ["3440x1440@143.97Hz", "3440x1440@59.97Hz"],
  nativeMode: { width: 3440, height: 1440, refreshRate: 143.97 }
}, trI18n)
assert.equal(insight.title, "Daha yüksek yenileme hızı kullanılabilir")
assert.equal(insight.nativeLabel, "3440 × 1440 · en fazla 144 Hz")
assert.equal(insight.detail, "Sürücü yerel çözünürlükte 144 Hz sunuyor; şu an 60 Hz kullanılıyor.")

// Test TopologyModel.js overlap code and translation.
const overlapPayload = [
  { name: "DP-1", x: 0, y: 0, width: 1920, height: 1080, refreshRate: 60, scale: 1, transform: 0 },
  { name: "DP-2", x: 100, y: 0, width: 1920, height: 1080, refreshRate: 60, scale: 1, transform: 0 }
]
const overlapValidation = Topology.validateTopologyPayload(overlapPayload, trI18n)
assert.equal(overlapValidation.valid, false)
assert.equal(overlapValidation.code, "overlap")
assert.equal(overlapValidation.reason, "DP-1 ve DP-2 çakışıyor")

// Re-enabling a disabled display at 0,0 must still auto-place beside even when overlap reason is translated.
const toggleAuto = Topology.prepareTogglePreview([
  { name: "eDP-1", enabled: true, x: 0, y: 0, width: 1920, height: 1080, refreshRate: 60, scale: 1, transform: 0 },
  { name: "DP-1", enabled: false, x: 0, y: 0, width: 1920, height: 1080, refreshRate: 60, scale: 1, transform: 0 }
], {}, "DP-1", trI18n)
assert.equal(toggleAuto.valid, true)
assert.equal(toggleAuto.proposed.find(d => d.name === "DP-1").x, 1920)

assert.equal(Topology.transportLabel("internal", trI18n), "Dahili")
assert.equal(Topology.transportLabel("displayport", trI18n), "DisplayPort")
assert.equal(Topology.explainBackendReport('[{"code":"mode-adjusted","output":"DP-1"}]\n', trI18n),
  "Dizgici DP-1 üzerinde farklı bir mod kullandı.")

const dupOneChange = Topology.prepareDuplicatePreview([
  { name: "eDP-1", width: 1920, height: 1080, refreshRate: 60, recommendedResolution: "1920x1080",
    availableModes: ["1920x1080@60.00Hz"] },
  { name: "DP-1", width: 1280, height: 720, refreshRate: 60, recommendedResolution: "1920x1080",
    availableModes: ["1920x1080@60.00Hz", "1280x720@60.00Hz"] }
], {}, "eDP-1", trI18n)
assert.equal(dupOneChange.summary, "Yineleme 1920 × 1080 @ 60 Hz kullanıyor; 1 ekran modu değişir.")

// Test StudioModel.js overlap detection with translated Topology validation + translated health/summary.
const health = studioContext.displayHealth([
  { name: "DP-1", enabled: true, x: 0, y: 0, width: 1920, height: 1080, refreshRate: 60, scale: 1, transform: 0, availableModes: ["1920x1080@60.00Hz"] },
  { name: "DP-2", enabled: false, x: 0, y: 0, width: 1920, height: 1080, refreshRate: 60, scale: 1, transform: 0, availableModes: ["1920x1080@60.00Hz"] },
  { name: "DP-3", enabled: true, x: 100, y: 0, width: 1920, height: 1080, refreshRate: 60, scale: 1, transform: 0, availableModes: ["1920x1080@60.00Hz"] }
], { status: "exact" }, {}, false, Topology, trI18n)
assert.ok(health.issues.some(i => i.code === "disabled" && i.message === "2. Ekran devre dışı (bu kasıtlı olabilir)."))
assert.ok(health.issues.some(i => i.code === "overlap" && i.message === "Bağımsız ekran alanları çakışıyor."))

const okHealth = studioContext.displayHealth([
  { name: "DP-1", enabled: true, x: 0, y: 0, width: 1920, height: 1080, refreshRate: 60, scale: 1, transform: 0, availableModes: ["1920x1080@60.00Hz"] }
], { status: "exact" }, {}, false, Topology, trI18n)
assert.equal(okHealth.summary, "Geçerli anlık görüntüde sorun algılanmadı.")

const rec = studioContext.recommendedSetup([
  { name: "DP-1", enabled: true, x: 0, y: 0, width: 1920, height: 1080, refreshRate: 60, scale: 1, transform: 0, availableModes: ["1920x1080@60.00Hz"] }
], "extend", Topology, trI18n)
assert.equal(rec.summary, "Tüm ekranları yan yana etkinleştir.")

// Test I18n.js shared helpers directly and vm/QML fallback paths (no require).
assert.equal(I18n.tr(null, "k", "Display %1", [2]), "Display 2")
assert.equal(I18n.tr(trI18n, "topology.constraint.output_lost", "%1 disconnected", ["Monitor %1"]), "Monitor %1 disconnected")
assert.equal(I18n.trn(trI18n, "topology.duplicate.common_mode_changes", 1, "fallback", ["1920", "1080", "60", "1"]),
  "Yineleme 1920 × 1080 @ 60 Hz kullanıyor; 1 ekran modu değişir.")
assert.equal(I18n.fmtNum(null, 59.94, 2), "59.94")
assert.equal(I18n.fmtNum(trI18n, 59.94, 2), "59,94")

const modelVm = {}
vm.runInNewContext(fs.readFileSync(path.join(__dirname, "../Model.js"), "utf8"), modelVm)
assert.equal(modelVm.brightnessName(98), "Sun blast")
assert.equal(modelVm.brightnessName(98, trI18n), "Güneş patlaması")
assert.equal(modelVm.availableResolutions(["1920x1080@60.00Hz"], "1920x1080")[0].label, "1920 × 1080 (Recommended)")
assert.equal(modelVm.availableResolutions(["1920x1080@60.00Hz"], "1920x1080", trI18n)[0].label, "1920 × 1080 (Önerilen)")

const topoVm = {}
vm.runInNewContext(fs.readFileSync(path.join(__dirname, "../TopologyModel.js"), "utf8"), topoVm)
assert.equal(topoVm.validateTopologyPayload(overlapPayload).reason, "DP-1 and DP-2 would overlap")
assert.equal(topoVm.validateTopologyPayload(overlapPayload, trI18n).reason, "DP-1 ve DP-2 çakışıyor")

console.log("i18n models tests passed")
