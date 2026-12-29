import React, { useEffect, useLayoutEffect, useRef, useState } from 'react';
import { createPortal } from 'react-dom';
import { savePdfBlob } from '../utils/whatsapp';
import './InvoicePdfViewer.css';

const PANEL_W = 920;
const PANEL_H = 560;

function clamp(n, min, max) {
  return Math.min(Math.max(n, min), max);
}

/**
 * In-app PDF preview docked near the button you clicked (viewport-fixed via portal).
 */
export default function InvoicePdfViewer({ blob, transactionId, title, anchorRect, onClose }) {
  const iframeRef = useRef(null);
  const panelRef = useRef(null);
  const [url, setUrl] = useState(null);
  const [pos, setPos] = useState({ top: 16, left: 16, width: PANEL_W, height: PANEL_H });

  useLayoutEffect(() => {
    const margin = 12;
    const vw = window.innerWidth;
    const vh = window.innerHeight;
    const width = Math.min(PANEL_W, vw - margin * 2);
    const height = Math.min(PANEL_H, vh - margin * 2);

    let top = margin;
    let left = (vw - width) / 2;

    if (anchorRect) {
      const below = anchorRect.bottom + 8;
      const above = anchorRect.top - height - 8;
      top = below + height <= vh - margin ? below : above >= margin ? above : margin;
      left = clamp(anchorRect.left + anchorRect.width / 2 - width / 2, margin, vw - width - margin);
    }

    setPos({ top, left, width, height });
  }, [anchorRect]);

  useEffect(() => {
    if (!blob) return undefined;
    const objectUrl = URL.createObjectURL(blob);
    setUrl(objectUrl);
    return () => {
      URL.revokeObjectURL(objectUrl);
      setUrl(null);
    };
  }, [blob]);

  useEffect(() => {
    const prev = document.body.style.overflow;
    document.body.style.overflow = 'hidden';
    return () => {
      document.body.style.overflow = prev;
    };
  }, []);

  useEffect(() => {
    const onKey = (e) => {
      if (e.key === 'Escape') onClose?.();
    };
    window.addEventListener('keydown', onKey);
    return () => window.removeEventListener('keydown', onKey);
  }, [onClose]);

  const heading = title || `Invoice #${transactionId}`;

  const handleDownload = () => {
    if (blob) savePdfBlob(blob, transactionId);
  };

  const handlePrint = () => {
    try {
      const frame = iframeRef.current;
      if (frame?.contentWindow) {
        frame.contentWindow.focus();
        frame.contentWindow.print();
        return;
      }
    } catch {
      /* fallback */
    }
    if (url) {
      const w = window.open(url, '_blank');
      if (w) {
        w.onload = () => {
          try {
            w.focus();
            w.print();
          } catch {
            /* ignore */
          }
        };
      }
    }
  };

  if (!blob) return null;

  const ui = (
    <div className="pdf-viewer-overlay" role="dialog" aria-modal="true" aria-label="Invoice PDF preview">
      <button type="button" className="pdf-viewer-backdrop" aria-label="Close preview" onClick={onClose} />
      <div
        ref={panelRef}
        className="pdf-viewer-panel pdf-viewer-panel--anchored"
        style={{ top: pos.top, left: pos.left, width: pos.width, height: pos.height }}
      >
        <header className="pdf-viewer-toolbar">
          <h3>{heading}</h3>
          <div className="pdf-viewer-actions">
            <button type="button" className="pdf-viewer-btn" onClick={handlePrint}>
              Print
            </button>
            <button type="button" className="pdf-viewer-btn primary" onClick={handleDownload}>
              Download
            </button>
            <button type="button" className="pdf-viewer-btn ghost" onClick={onClose}>
              Close
            </button>
          </div>
        </header>
        <div className="pdf-viewer-body">
          {url ? (
            <iframe ref={iframeRef} title={heading} src={url} className="pdf-viewer-frame" />
          ) : (
            <p className="pdf-viewer-loading">Loading preview…</p>
          )}
        </div>
        <p className="pdf-viewer-hint">Print or Download — Safari may also show controls inside the PDF.</p>
      </div>
    </div>
  );

  return createPortal(ui, document.body);
}
