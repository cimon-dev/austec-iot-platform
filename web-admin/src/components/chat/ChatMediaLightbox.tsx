"use client";

import React, { useState, useEffect } from "react";
import { X, ChevronLeft, ChevronRight, ZoomIn, ZoomOut, Download } from "lucide-react";

export interface LightboxImageItem {
  url: string;
  name?: string;
  senderName?: string;
  time?: string;
}

export function ChatMediaLightbox({
  images,
  initialIndex = 0,
  onClose,
}: {
  images: LightboxImageItem[];
  initialIndex: number;
  onClose: () => void;
}) {
  const [index, setIndex] = useState(
    Math.max(0, Math.min(initialIndex, Math.max(0, images.length - 1)))
  );
  const [zoom, setZoom] = useState(1);

  useEffect(() => {
    setZoom(1);
  }, [index]);

  useEffect(() => {
    const onKey = (e: KeyboardEvent) => {
      if (e.key === "Escape") onClose();
      if (e.key === "ArrowLeft") setIndex((i) => (i > 0 ? i - 1 : i));
      if (e.key === "ArrowRight") setIndex((i) => (i < images.length - 1 ? i + 1 : i));
    };
    window.addEventListener("keydown", onKey);
    return () => window.removeEventListener("keydown", onKey);
  }, [images.length, onClose]);

  if (!images.length) return null;
  const current = images[index];

  return (
    <div
      className="fixed inset-0 z-[100] bg-black/92 flex flex-col select-none"
      onClick={onClose}
    >
      {/* Top Bar */}
      <div
        className="px-5 py-3 flex items-center justify-between text-white bg-gradient-to-b from-black/70 to-transparent"
        onClick={(e) => e.stopPropagation()}
      >
        <div className="min-w-0">
          <div className="text-sm font-semibold truncate">
            {current.senderName || current.name || "Hình ảnh"}
          </div>
          {current.time && (
            <div className="text-[11px] text-white/65">{current.time}</div>
          )}
        </div>

        <div className="flex items-center gap-2">
          {images.length > 1 && (
            <span className="px-2.5 py-1 rounded-full bg-white/15 text-xs font-semibold">
              {index + 1} / {images.length}
            </span>
          )}
          <button
            type="button"
            onClick={() => setZoom((z) => Math.max(0.75, +(z - 0.35).toFixed(2)))}
            title="Thu nhỏ"
            className="p-2 rounded-full hover:bg-white/15 cursor-pointer"
          >
            <ZoomOut className="w-4 h-4" />
          </button>
          <button
            type="button"
            onClick={() => setZoom((z) => Math.min(3, +(z + 0.35).toFixed(2)))}
            title="Phóng to"
            className="p-2 rounded-full hover:bg-white/15 cursor-pointer"
          >
            <ZoomIn className="w-4 h-4" />
          </button>
          <a
            href={current.url}
            download={current.name || "image.jpg"}
            target="_blank"
            rel="noreferrer"
            title="Tải ảnh xuống"
            className="p-2 rounded-full hover:bg-white/15 cursor-pointer"
          >
            <Download className="w-4 h-4" />
          </a>
          <button
            type="button"
            onClick={onClose}
            title="Đóng"
            className="p-2 rounded-full hover:bg-white/15 cursor-pointer"
          >
            <X className="w-5 h-5" />
          </button>
        </div>
      </div>

      {/* Main Image */}
      <div className="flex-1 relative flex items-center justify-center overflow-hidden p-4">
        {index > 0 && (
          <button
            type="button"
            onClick={(e) => {
              e.stopPropagation();
              setIndex((i) => i - 1);
            }}
            className="absolute left-4 z-10 w-10 h-10 rounded-full bg-white/15 hover:bg-white/25 text-white flex items-center justify-center cursor-pointer"
          >
            <ChevronLeft className="w-6 h-6" />
          </button>
        )}

        <img
          src={current.url}
          alt={current.name || "Hình ảnh"}
          onClick={(e) => e.stopPropagation()}
          style={{ transform: `scale(${zoom})` }}
          className="max-w-full max-h-full object-contain rounded-lg transition-transform duration-150"
        />

        {index < images.length - 1 && (
          <button
            type="button"
            onClick={(e) => {
              e.stopPropagation();
              setIndex((i) => i + 1);
            }}
            className="absolute right-4 z-10 w-10 h-10 rounded-full bg-white/15 hover:bg-white/25 text-white flex items-center justify-center cursor-pointer"
          >
            <ChevronRight className="w-6 h-6" />
          </button>
        )}
      </div>
    </div>
  );
}

