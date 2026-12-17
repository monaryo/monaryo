// Monaryo web ödemesinin (sözleşme 3.11) tarayıcı yüzeyi; C# karşılığı Runtime/Unity/WebGLBrowser.cs.
// Adresteki parametreler ve pencere işaretleri yalnız beklemeyi yönlendirir; sonuç her zaman sunucudan okunur.
var MonaryoBrowserLibrary = {
  $MonaryoBrowserState: {
    popup: null,
    channel: null,
    onPageShow: null,
    abandoned: false,

    // Dönen bellek Unity tarafından serbest bırakılır.
    toText: function (value) {
      var text = value || '';
      var size = lengthBytesUTF8(text) + 1;
      var pointer = _malloc(size);
      stringToUTF8(text, pointer, size);
      return pointer;
    },

    openChannel: function () {
      try {
        return typeof BroadcastChannel === 'undefined' ? null : new BroadcastChannel('monaryo.checkout');
      } catch (error) {
        return null;
      }
    },

    stop: function () {
      if (MonaryoBrowserState.channel) MonaryoBrowserState.channel.close();
      if (MonaryoBrowserState.onPageShow) window.removeEventListener('pageshow', MonaryoBrowserState.onPageShow);
      MonaryoBrowserState.channel = null;
      MonaryoBrowserState.onPageShow = null;
    },
  },

  MonaryoBrowser_Href: function () {
    return MonaryoBrowserState.toText(window.location.href);
  },

  MonaryoBrowser_Language: function () {
    return MonaryoBrowserState.toText(navigator.language);
  },

  MonaryoBrowser_HasFocus: function () {
    return document.hasFocus() ? 1 : 0;
  },

  MonaryoBrowser_Navigate: function (url) {
    window.location.assign(UTF8ToString(url));
  },

  MonaryoBrowser_ReplaceAddress: function (url) {
    try {
      window.history.replaceState(window.history.state, '', UTF8ToString(url));
    } catch (error) {
      // Adres temizlenemezse (ör. korumalı iframe) sonuç değişmez; parametre bir sonraki açılışta yeniden sorgulanır.
    }
  },

  MonaryoBrowser_OpenPopup: function () {
    try {
      var popup = window.open('', 'monaryo_checkout', 'popup=yes,width=480,height=760');
      if (!popup || popup.closed) return 0;
      // Sağlayıcı sayfası açan sayfayı yönlendirememeli.
      popup.opener = null;
      MonaryoBrowserState.popup = popup;
      return 1;
    } catch (error) {
      return 0;
    }
  },

  MonaryoBrowser_IsPopupClosed: function () {
    return !MonaryoBrowserState.popup || MonaryoBrowserState.popup.closed ? 1 : 0;
  },

  MonaryoBrowser_NavigatePopup: function (url) {
    if (!MonaryoBrowserState.popup) return;
    MonaryoBrowserState.popup.location.href = UTF8ToString(url);
    MonaryoBrowserState.popup.focus();
  },

  MonaryoBrowser_ClosePopup: function () {
    var popup = MonaryoBrowserState.popup;
    MonaryoBrowserState.popup = null;
    try {
      if (popup && !popup.closed) popup.close();
    } catch (error) {
      // Bağı kopmuş pencere kapatılamaz; kullanıcı kendisi kapatır.
    }
  },

  MonaryoBrowser_StartListening: function (checkoutId) {
    var id = UTF8ToString(checkoutId);
    MonaryoBrowserState.stop();
    MonaryoBrowserState.abandoned = false;
    MonaryoBrowserState.channel = MonaryoBrowserState.openChannel();
    if (MonaryoBrowserState.channel) {
      MonaryoBrowserState.channel.onmessage = function (event) {
        var data = event.data;
        if (data && data.checkoutId === id && data.cancelled === true) MonaryoBrowserState.abandoned = true;
      };
    }
    // Sağlayıcı sayfasından "geri" ile dönülünce sayfa bellekten (bfcache) canlanır.
    MonaryoBrowserState.onPageShow = function (event) {
      if (event.persisted) MonaryoBrowserState.abandoned = true;
    };
    window.addEventListener('pageshow', MonaryoBrowserState.onPageShow);
  },

  MonaryoBrowser_StopListening: function () {
    MonaryoBrowserState.stop();
  },

  MonaryoBrowser_IsAbandoned: function () {
    return MonaryoBrowserState.abandoned ? 1 : 0;
  },

  MonaryoBrowser_FinishPopup: function (checkoutId, cancelled) {
    var channel = MonaryoBrowserState.openChannel();
    if (channel) {
      channel.postMessage({ checkoutId: UTF8ToString(checkoutId), cancelled: cancelled !== 0 });
      channel.close();
    }
    window.close();
  },
};

autoAddDeps(MonaryoBrowserLibrary, '$MonaryoBrowserState');
mergeInto(LibraryManager.library, MonaryoBrowserLibrary);
