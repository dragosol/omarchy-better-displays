// Shared translation adapter for Better Displays Pro QML and JS modules.
// Keeps standalone Node.js callers working with English fallbacks when no
// translator is provided.

function formatArgs(template, args) {
  var text = String(template === undefined || template === null ? "" : template)
  var values = Array.isArray(args) ? args : Array.prototype.slice.call(arguments, 1)
  if (!values.length) return text
  return text.replace(/%([1-9]\d*)/g, function(match, indexText) {
    var index = Number(indexText) - 1
    return index >= 0 && index < values.length && values[index] !== undefined
      ? String(values[index])
      : match
  })
}

function defaultFormatNumber(value, decimals) {
  var number = Number(value)
  if (!isFinite(number)) return String(value)
  return decimals !== undefined ? number.toFixed(decimals) : String(number)
}

function createTranslator(strings, formatNumberFn) {
  var fmt = typeof formatNumberFn === "function" ? formatNumberFn : defaultFormatNumber
  var hasStrings = strings && typeof strings.t === "function"
  var hasPlural = strings && typeof strings.tn === "function"
  return {
    t: function(key, fallback, args) {
      var raw = hasStrings ? strings.t(key, fallback) : (fallback !== undefined ? fallback : key)
      return args && args.length ? formatArgs(raw, args) : String(raw)
    },
    tn: function(key, count, fallback, args) {
      var raw = hasPlural ? strings.tn(key, count, fallback) : (fallback !== undefined ? fallback : key)
      return args && args.length ? formatArgs(raw, args) : String(raw)
    },
    formatNumber: fmt
  }
}

function resolve(i18n) {
  if (i18n && typeof i18n.t === "function") {
    return {
      t: function(key, fallback, args) {
        var raw = i18n.t(key, fallback)
        return args && args.length ? formatArgs(raw, args) : String(raw)
      },
      tn: function(key, count, fallback, args) {
        var raw = typeof i18n.tn === "function"
          ? i18n.tn(key, count, fallback)
          : (fallback !== undefined ? fallback : key)
        return args && args.length ? formatArgs(raw, args) : String(raw)
      },
      formatNumber: typeof i18n.formatNumber === "function" ? i18n.formatNumber : defaultFormatNumber
    }
  }
  return createTranslator(null, defaultFormatNumber)
}

function tr(i18n, key, fallback, args) {
  var raw = i18n && typeof i18n.t === "function"
    ? i18n.t(key, fallback)
    : (fallback !== undefined ? fallback : key)
  return args && args.length ? formatArgs(raw, args) : String(raw)
}

function trn(i18n, key, count, fallback, args) {
  var raw = i18n && typeof i18n.tn === "function"
    ? i18n.tn(key, count, fallback)
    : (fallback !== undefined ? fallback : key)
  return args && args.length ? formatArgs(raw, args) : String(raw)
}

function fmtNum(i18n, value, decimals) {
  if (i18n && typeof i18n.formatNumber === "function")
    return i18n.formatNumber(value, decimals)
  return defaultFormatNumber(value, decimals)
}

if (typeof module !== "undefined") {
  module.exports = {
    formatArgs: formatArgs,
    defaultFormatNumber: defaultFormatNumber,
    createTranslator: createTranslator,
    resolve: resolve,
    tr: tr,
    trn: trn,
    fmtNum: fmtNum
  }
}
