// DashCast 央视频 & 网页视频自动全屏与流嗅探脚本
(function () {
  if (window.__dashcastBridgeInstalled) return;
  window.__dashcastBridgeInstalled = true;

  function postMessageSafe(type, payload) {
    try {
      if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.dashcast) {
        window.webkit.messageHandlers.dashcast.postMessage({ type: type, payload: payload || {} });
      }
    } catch (_) {}
  }

  // 1. 嗅探页面动态加载的公开 .m3u8 地址（若存在可直接供原生 AVPlayer 播放）
  const origFetch = window.fetch;
  if (typeof origFetch === 'function') {
    window.fetch = function (input, init) {
      try {
        const url = typeof input === 'string' ? input : (input && input.url);
        if (url && /\.m3u8(\?|$)/i.test(url)) {
          postMessageSafe('detectedHLS', { url: url });
        }
      } catch (_) {}
      return origFetch.apply(this, arguments);
    };
  }

  const origXHROpen = XMLHttpRequest.prototype.open;
  XMLHttpRequest.prototype.open = function (method, url) {
    try {
      if (typeof url === 'string' && /\.m3u8(\?|$)/i.test(url)) {
        postMessageSafe('detectedHLS', { url: url });
      }
    } catch (_) {}
    return origXHROpen.apply(this, arguments);
  };

  // 2. 自动把页面内主 <video> 置顶全屏并尝试播放/取消静音
  function applyFullscreenVideoStyle() {
    const videos = Array.from(document.querySelectorAll('video'));
    if (!videos.length) return false;

    const target = videos.sort((a, b) => (b.clientWidth * b.clientHeight) - (a.clientWidth * a.clientHeight))[0];
    if (!target) return false;

    target.setAttribute('playsinline', 'true');
    target.setAttribute('webkit-playsinline', 'true');
    target.style.position = 'fixed';
    target.style.top = '0';
    target.style.left = '0';
    target.style.width = '100vw';
    target.style.height = '100vh';
    target.style.objectFit = window.__dashcastAspectFill ? 'cover' : 'contain';
    target.style.backgroundColor = '#000';
    target.style.zIndex = '2147483647';

    document.documentElement.style.background = '#000';
    document.body.style.background = '#000';
    document.body.style.overflow = 'hidden';

    if (target.paused) {
      target.muted = false;
      const p = target.play();
      if (p && typeof p.catch === 'function') {
        p.catch(() => {
          target.muted = true;
          target.play().catch(() => {});
        });
      }
    }

    if (target.currentSrc && /\.m3u8(\?|$)/i.test(target.currentSrc)) {
      postMessageSafe('detectedHLS', { url: target.currentSrc });
    }
    postMessageSafe('videoReady', {
      paused: target.paused,
      muted: target.muted,
      width: target.videoWidth || 0,
      height: target.videoHeight || 0
    });
    return true;
  }

  // 3. 暴露给原生侧调用的控制命令
  window.__dashcastFocusVideo = function (aspectFill) {
    window.__dashcastAspectFill = !!aspectFill;
    return applyFullscreenVideoStyle();
  };

  window.__dashcastTogglePlayback = function () {
    const v = document.querySelector('video');
    if (!v) return false;
    if (v.paused) {
      v.muted = false;
      v.play().catch(() => {});
      return true;
    } else {
      v.pause();
      return false;
    }
  };

  window.__dashcastScroll = function (dx, dy) {
    window.scrollBy({ left: dx, top: dy, behavior: 'smooth' });
  };

  window.__dashcastClickCenter = function () {
    const el = document.elementFromPoint(window.innerWidth / 2, window.innerHeight / 2);
    if (el) el.click();
  };

  // 自动轮询 + DOM 变更监听，确保央视频 SPA 异步加载或切源重建 <video> 后始终保持全屏播放
  if (window.__dashcastAutoFullscreen) {
    setInterval(() => {
      applyFullscreenVideoStyle();
    }, 1200);

    if (typeof MutationObserver === 'function') {
      const observer = new MutationObserver(() => {
        if (document.querySelector('video')) {
          applyFullscreenVideoStyle();
        }
      });
      if (document.documentElement) {
        observer.observe(document.documentElement, { childList: true, subtree: true });
      }
    }
  }
})();
