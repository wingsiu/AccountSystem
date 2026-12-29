/**
 * Manual WhatsApp send from the browser.
 * iPhone: Share must run on a second tap after PDF is loaded (iOS user-gesture rule).
 */
const MODE_KEY = 'whatsapp_send_mode';

/** @typedef {'share' | 'app' | 'web'} WhatsAppSendMode */

export const isMobileDevice = () => {
  const ua = navigator.userAgent;
  if (/iPhone|iPad|iPod|Android/i.test(ua)) return true;
  // iPadOS 13+ often sends desktop Macintosh UA
  if (navigator.maxTouchPoints > 1 && /Macintosh/i.test(ua)) return true;
  return false;
};

export const canShareInvoicePdf = () => {
  if (!navigator.share || !navigator.canShare) return false;
  try {
    const probe = new File(['%PDF'], 'probe.pdf', { type: 'application/pdf' });
    return navigator.canShare({ files: [probe] });
  } catch {
    return false;
  }
};

export const shareModeAvailable = () => isMobileDevice() && canShareInvoicePdf();

/** @returns {WhatsAppSendMode} */
export const getWhatsAppSendMode = () => {
  try {
    const stored = localStorage.getItem(MODE_KEY);
    if (stored === 'app' || stored === 'web') return stored;
    if (stored === 'share' && shareModeAvailable()) return 'share';
  } catch {
    /* ignore */
  }
  return isMobileDevice() ? 'app' : 'app';
};

/** @param {WhatsAppSendMode} mode */
export const setWhatsAppSendMode = (mode) => {
  try {
    localStorage.setItem(MODE_KEY, mode);
  } catch {
    /* ignore */
  }
};

export const cycleWhatsAppSendMode = () => {
  const order = /** @type {WhatsAppSendMode[]} */ (['app', 'web']);
  const current = getWhatsAppSendMode();
  const idx = Math.max(0, order.indexOf(current));
  const next = order[(idx + 1) % order.length];
  setWhatsAppSendMode(next);
  return next;
};

export const sendModeLabel = (mode) => {
  if (mode === 'share') return 'Share (iPhone)';
  if (mode === 'web') return 'Browser';
  return 'Desktop';
};

/** Match backend StudentsController.normalizeHKPhone */
export const normalizeHKPhone = (input) => {
  if (!input || !String(input).trim()) return null;
  let s = String(input).trim().replace(/\s/g, '').replace(/-/g, '');
  if (s.startsWith('+')) s = s.slice(1);
  const digits = s.replace(/\D/g, '');
  if (!digits) return null;
  if (digits.length === 8 && /^[569]/.test(digits)) return `852${digits}`;
  if (digits.startsWith('852')) return digits;
  return digits;
};

/** Build WA links from phone + message (always matches latest inv.message). */
export const buildWhatsAppLinks = (phone, message) => {
  const digits = normalizeHKPhone(phone);
  const text = (message || '').trim();
  if (!digits || !text) return null;
  const encoded = encodeURIComponent(text);
  return {
    app: `whatsapp://send?phone=${digits}&text=${encoded}`,
    web: `https://wa.me/${digits}?text=${encoded}`,
  };
};

/** @returns {boolean} */
export const openWhatsApp = (inv, { forceWeb = false } = {}) => {
  const rebuilt = buildWhatsAppLinks(inv?.whatsapp, inv?.message);
  const appUrl = rebuilt?.app || inv?.wa_app_link || inv?.wa_link;
  const webUrl = rebuilt?.web || inv?.wa_web_link || (appUrl?.startsWith('https://') ? appUrl : null);
  const useWeb = forceWeb || (isMobileDevice() && webUrl);

  const tryOpenNewTab = (url) => {
    try {
      const w = window.open(url, '_blank', 'noopener,noreferrer');
      return Boolean(w);
    } catch {
      return false;
    }
  };

  const tryOpenAppScheme = (url) => {
    try {
      // Using an iframe triggers the app without opening a blank tab
      // and without unloading the current page (so PDF can still download).
      const iframe = document.createElement('iframe');
      iframe.style.display = 'none';
      iframe.src = url;
      document.body.appendChild(iframe);
      window.setTimeout(() => iframe.remove(), 1500);
      return true;
    } catch {
      return false;
    }
  };

  if (useWeb && webUrl) {
    // Important: do not navigate away, otherwise PDF generation/download won’t run.
    // If popup is blocked, we keep the current page so PDF still downloads.
    tryOpenNewTab(webUrl);
    return false;
  }

  if (appUrl?.startsWith('whatsapp://')) {
    // Do NOT open a new tab showing the whatsapp:// URL.
    // Trigger the app scheme without navigating away.
    return tryOpenAppScheme(appUrl);
  }

  if (webUrl) {
    tryOpenNewTab(webUrl);
  }
  return false;
};

/**
 * iOS Safari: call from a direct click handler after PDF blob is already in memory.
 * Do not await before calling navigator.share.
 */
export const sharePdfFromCache = (blob, transactionId, message, { onOk, onErr } = {}) => {
  const filename = `invoice-${transactionId}.pdf`;
  const file = new File([blob], filename, { type: 'application/pdf' });
  const withText = { files: [file], text: message, title: `Invoice #${transactionId}` };
  const filesOnly = { files: [file], title: `Invoice #${transactionId}` };

  let payload = filesOnly;
  try {
    if (message && navigator.canShare?.(withText)) payload = withText;
    else if (!navigator.canShare?.(filesOnly)) {
      onErr?.(new Error('Share not available — use WA + PDF instead'));
      return;
    }
  } catch {
    onErr?.(new Error('Share not available'));
    return;
  }

  navigator.share(payload).then(() => onOk?.()).catch((e) => {
    if (e?.name !== 'AbortError') onErr?.(e);
  });
};

export const openPdfPreview = (blob, transactionId, { targetWindow } = {}) => {
  const url = URL.createObjectURL(blob);
  try {
    if (targetWindow && !targetWindow.closed) {
      targetWindow.location.href = url;
    } else {
      window.open(url, '_blank', 'noopener,noreferrer');
    }
  } catch {
    // ignore
  }
  window.setTimeout(() => URL.revokeObjectURL(url), 5 * 60 * 1000);
  return `invoice-${transactionId}.pdf`;
};

export const savePdfBlob = (blob, transactionId) => {
  const filename = `invoice-${transactionId}.pdf`;
  const url = URL.createObjectURL(blob);
  const a = document.createElement('a');
  a.href = url;
  a.download = filename;
  // Some browsers cancel the download if the blob URL is revoked immediately.
  document.body.appendChild(a);
  a.click();
  a.remove();
  window.setTimeout(() => URL.revokeObjectURL(url), 30 * 1000);
  return filename;
};

export const copyToClipboard = async (text) => {
  try {
    await navigator.clipboard.writeText(text);
    return true;
  } catch {
    return false;
  }
};

/** Axios blob responses return errors as Blob — parse for UI messages. */
export async function parseApiError(err, fallback = 'Request failed') {
  const data = err?.response?.data;
  if (data instanceof Blob) {
    try {
      const text = await data.text();
      if (text.trim().startsWith('{')) {
        const json = JSON.parse(text);
        return json.reason || json.error || json.message || fallback;
      }
      if (text.trim()) return text.trim();
    } catch {
      /* ignore */
    }
  }
  return err?.response?.data?.reason || err?.response?.data?.message || err?.message || fallback;
}

export async function assertPdfBlob(blob) {
  if (!(blob instanceof Blob) || blob.size < 100) {
    throw new Error('PDF empty or missing — check backend / scripts npm install');
  }
  const buf = await blob.slice(0, 5).arrayBuffer();
  const sig = String.fromCharCode(...new Uint8Array(buf));
  if (!sig.startsWith('%PDF')) {
    throw new Error('Server did not return a PDF — log in again or check backend logs');
  }
}

export const getWhatsAppOpenMode = () => (getWhatsAppSendMode() === 'web' ? 'web' : 'app');

export const setWhatsAppOpenMode = (mode) => {
  setWhatsAppSendMode(mode === 'web' ? 'web' : 'app');
};
