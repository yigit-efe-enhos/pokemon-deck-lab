/* Completed engine replies can be larger than the localStorage quota. Keep them in IndexedDB;
   small per-chat drafts and reading positions can be saved synchronously as the player types. */
window.ConversationHistory = (function () {
  "use strict";
  var db, fallbackKey = "dl.history.v3";
  function read(key) {
    try { return JSON.parse(localStorage.getItem(key)); } catch (_) { return null; }
  }
  function open() {
    return new Promise(function (resolve) {
      var request;
      try { request = indexedDB.open("deck-lab-chats", 1); }
      catch (_) { resolve(); return; }
      request.onupgradeneeded = function () {
        var database = request.result;
        database.createObjectStore("turns", { keyPath: "id" });
        database.createObjectStore("session");
      };
      request.onsuccess = function () { db = request.result; resolve(); };
      request.onerror = function () { resolve(); };
    });
  }
  function load() {
    return open().then(function () {
      if (!db) return read(fallbackKey);
      return new Promise(function (resolve, reject) {
        var tx = db.transaction(["turns", "session"]);
        var meta = tx.objectStore("session").get("current"), turns = tx.objectStore("turns").getAll();
        tx.oncomplete = function () {
          if (!meta.result) {
            var fallback = read(fallbackKey);
            if (fallback) save(fallback, fallback.chats.flatMap(function (chat) { return chat.entries; }));
            resolve(fallback); return;
          }
          var byId = new Map(turns.result.map(function (turn) { return [turn.id, turn]; }));
          var session = meta.result;
          session.chats.forEach(function (chat) {
            chat.entries = chat.entries.map(function (id) { return byId.get(id); });
          });
          resolve(session);
        };
        tx.onabort = function () { reject(tx.error); };
      });
    }).catch(function () {
      db = null; storageError();
      return read(fallbackKey);
    });
  }
  function save(state, changed, removed) {
    var meta = {
      chats: state.chats.map(function (chat) { return { id: chat.id, entries: chat.entries.map(function (e) { return e.id; }) }; }),
      revs: state.revs, nextId: state.nextId, animated: state.animated
    };
    if (!db) {
      meta.chats = state.chats.map(function (chat) { return { id: chat.id, entries: chat.entries }; });
      localStorage.setItem(fallbackKey, JSON.stringify(meta));
      return;
    }
    var tx = db.transaction(["turns", "session"], "readwrite"), turns = tx.objectStore("turns");
    changed.forEach(function (entry) { turns.put(entry); });
    (removed || []).forEach(function (entry) { turns.delete(entry.id); });
    tx.objectStore("session").put(meta, "current");
    var stored = new Promise(function (resolve) {
      tx.oncomplete = resolve;
      tx.onabort = function () { storageError(); resolve(); };
    });
    if (tx.commit) tx.commit();
    return stored;
  }
  function storageError() {
    var note = document.getElementById("history-error");
    note.hidden = false;
  }
  return { load: load, save: save, read: read, storageError: storageError };
})();
