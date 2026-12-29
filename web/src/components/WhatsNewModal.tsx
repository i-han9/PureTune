import React, { useEffect } from 'react';
import { Sparkles, LayoutGrid, Compass, Music2, Sliders, X, ArrowRight } from 'lucide-react';
import { useModalPresence } from './useModalPresence';

interface WhatsNewModalProps {
  open: boolean;
  version: string;
  onClose: () => void;
}

const HIGHLIGHTS = [
  {
    icon: LayoutGrid,
    title: '全新 GPU 渲染引擎与精致视觉',
    desc: 'WebView2 GPU 独立合成，内置离线 Inter Variable 并优先适配 SF Pro / 鸿蒙黑体；升级编辑风官方排行榜、磨砂玻璃质感、浅色底栏描边与全新托盘菜单。',
  },
  {
    icon: Compass,
    title: '歌手页与搜索页全面重构',
    desc: '居中舞台歌手页支持双平台分页拉取最多 500 张专辑，新增独立「全部歌曲 / 全部专辑」二级页；搜索页升级五大模块并过滤非艺人账号，全站歌手名直达主页。',
  },
  {
    icon: Music2,
    title: '沉浸歌词与桌面歌词体验升级',
    desc: '恢复双层频谱海浪与纯黑防偏蓝取色，修复歌词全屏闪白与窗口贴边最大化流畅度；桌面歌词页模式新增上下渐隐开关与 60fps 纯白逐词扫色。',
  },
  {
    icon: Sliders,
    title: '更顺手的导航动效与发烧音频',
    desc: '前进/返回分方向滑入转场，支持鼠标侧键与 Alt+← 返回；队列抽屉自动居中定位当前曲目；完整保留 BASS 无缝连播、WASAPI 独占、64 位 EQ/3D 丽音与后台休眠降占用。',
  },
];

export const WhatsNewModal: React.FC<WhatsNewModalProps> = ({ open, version, onClose }) => {
  const modal = useModalPresence(open ? true : null);

  useEffect(() => {
    if (!open) return;
    const onKey = (e: KeyboardEvent) => {
      if (e.key === 'Escape') {
        e.stopPropagation();
        onClose();
      }
    };
    window.addEventListener('keydown', onKey, true);
    return () => window.removeEventListener('keydown', onKey, true);
  }, [open, onClose]);

  if (!modal.content) return null;

  return (
    <div
      {...modal.props}
      onClick={onClose}
      className="fixed inset-0 z-[59] bg-black/50 backdrop-blur-sm flex items-center justify-center p-6"
    >
      <section
        role="dialog"
        aria-modal="true"
        aria-label={`PureTune v${version} 更新说明`}
        onClick={(e) => e.stopPropagation()}
        style={{
          background: 'var(--panel-bg, var(--bg-modal))',
          border: '1px solid var(--border-strong)',
          boxShadow: '0 24px 64px rgba(0, 0, 0, 0.45)',
        }}
        className="glass-panel w-full max-w-[540px] max-h-[calc(100dvh-48px)] rounded-[24px] flex flex-col overflow-hidden text-[var(--text-primary)]"
      >
        {/* Header */}
        <header className="px-6 pt-6 pb-4 flex items-start justify-between gap-3">
          <div className="flex items-center gap-3.5">
            <div className="w-11 h-11 rounded-[12px] overflow-hidden shadow-md ring-1 ring-[var(--border-subtle)] shrink-0">
              <img src="./app.ico" alt="" draggable={false} className="w-full h-full scale-[1.08475]" />
            </div>
            <div>
              <div className="flex items-center gap-2">
                <h2 className="text-[19px] font-bold tracking-tight leading-tight">
                  欢迎来到 PureTune
                </h2>
                <span className="px-2 py-0.5 rounded-full text-[11px] font-semibold bg-[var(--accent-soft)] text-[var(--accent)] tnum">
                  v{version}
                </span>
              </div>
              <p className="text-[12.5px] text-[var(--text-secondary)] mt-0.5">
                全新 GPU 渲染引擎 · 视觉、歌手/搜索页与播控体验全面进化
              </p>
            </div>
          </div>
          <button
            onClick={onClose}
            aria-label="关闭更新说明"
            className="w-8 h-8 rounded-full hover:bg-[var(--bg-hover)] flex items-center justify-center text-[var(--text-secondary)] hover:text-[var(--text-primary)] transition-colors cursor-pointer shrink-0"
          >
            <X className="w-4 h-4" />
          </button>
        </header>

        {/* Highlights list */}
        <div className="px-6 pb-5 overflow-y-auto space-y-2.5">
          {HIGHLIGHTS.map((item) => {
            const Icon = item.icon;
            return (
              <div
                key={item.title}
                className="p-3.5 rounded-[14px] bg-[var(--bg-surface)] border border-[var(--border-subtle)] flex items-start gap-3"
              >
                <div className="w-8 h-8 rounded-[9px] bg-[var(--accent-soft)] text-[var(--accent)] flex items-center justify-center shrink-0 mt-0.5">
                  <Icon className="w-[16px] h-[16px]" strokeWidth={1.9} />
                </div>
                <div className="min-w-0 flex-1">
                  <div className="text-[13.5px] font-semibold text-[var(--text-primary)] leading-snug">
                    {item.title}
                  </div>
                  <p className="text-[12px] text-[var(--text-secondary)] leading-relaxed mt-1">
                    {item.desc}
                  </p>
                </div>
              </div>
            );
          })}
        </div>

        {/* Footer */}
        <footer className="px-6 py-4 border-t border-[var(--border-subtle)] flex items-center justify-between gap-3">
          <div className="flex items-center gap-1.5 text-[11.5px] text-[var(--text-muted)]">
            <Sparkles className="w-3.5 h-3.5 text-[var(--accent)]" />
            <span>下一步将为你指引左上角侧边栏与歌单入口</span>
          </div>
          <button
            onClick={onClose}
            className="px-5 h-9 rounded-full bg-[var(--accent)] hover:brightness-110 active:scale-[0.98] text-white text-[13px] font-semibold inline-flex items-center gap-1.5 shadow-sm transition cursor-pointer shrink-0"
          >
            <span>开始体验</span>
            <ArrowRight className="w-3.5 h-3.5" />
          </button>
        </footer>
      </section>
    </div>
  );
};
