const assert = require('node:assert/strict');
const fs = require('node:fs');
const vm = require('node:vm');

// The Keep/Revert countdown must not be covered by the panel or by the
// fullscreen arranger, and the arranger must give up its exclusive input.
const panel = fs.readFileSync(require.resolve('../Panel.qml'), 'utf8');
const handler = panel.match(/  onLayoutConfirmationPendingChanged: (\{[\s\S]*?\n  \})/)[1];
for (const opened of [false, true]) {
  const later = [];
  const root = {
    opened, expandedLayoutOpen: true, layoutConfirmationPending: true,
    close() { this.opened = false; }
  };
  vm.runInNewContext(handler, { root, Qt: { callLater: (fn) => later.push(fn) } });
  assert.equal(root.expandedLayoutOpen, false);
  later.forEach((fn) => fn.call(root)); // QML binds the method to root
  assert.equal(root.opened, false);
  assert.equal(root.layoutConfirmationPending, true);
}

const popupOpen = panel.match(/    open: (root\.opened[^\n]*)/)[1];
const arrangement = fs.readFileSync(require.resolve('../FullScreenArrangement.qml'), 'utf8');
const arrangementVisible = arrangement.match(/  visible: (controller\.expandedLayoutOpen[^\n]*)/)[1];
for (const pending of [false, true]) {
  const state = { opened: true, expandedLayoutOpen: true, layoutConfirmationPending: pending };
  assert.equal(vm.runInNewContext(popupOpen, { root: state }), !pending);
  assert.equal(vm.runInNewContext(arrangementVisible, { controller: state }), !pending);
}
console.log('confirmation countdown tests passed');
