// Redefine navigator.webdriver in the PAGE realm (not the sandbox).
// Content scripts see Xray wrappers; wrappedJSObject + exportFunction cross into page JS.
(function () {
  try {
    const pageWin = window.wrappedJSObject;
    const getter = exportFunction(function () { return false; }, pageWin);
    Object.defineProperty(pageWin.Navigator.prototype, 'webdriver', {
      get: getter, configurable: true
    });
  } catch (e) {
    try { Object.defineProperty(window.wrappedJSObject.navigator, 'webdriver', { get: function(){return false;}, configurable: true }); } catch (e2) {}
  }
})();
