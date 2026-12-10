'use strict';
// Loads a QML JavaScript module (".pragma library" or plain) for the tests in plain node:
// the pragma line is dropped and every  .import "x.js" as Alias  line is resolved to the exports of that
// file, relative to the importing file, the way the QML engine does it.
const fs = require('node:fs');
const path = require('node:path');
const vm = require('node:vm');

function loadQmlJs(file, cache = new Map()) {
  file = path.resolve(file);
  if (cache.has(file)) return cache.get(file);
  const ctx = {};
  cache.set(file, ctx);
  const src = fs.readFileSync(file, 'utf8')
    .replace(/^\.pragma library$/m, '')
    .replace(/^\.import\s+"([^"]+)"\s+as\s+(\w+)\s*$/mg, (_, rel, alias) => {
      ctx[alias] = loadQmlJs(path.join(path.dirname(file), rel), cache);
      return '';
    });
  vm.runInNewContext(src, ctx);
  return ctx;
}

module.exports = { loadQmlJs };
