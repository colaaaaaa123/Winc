//! 「未提交的更改」的横向滚动：各段共用标签的一个横向滚动位置，范围按各段的差异算。

use super::*;
use crate::app::diff::DiffHScroll;
use crate::theme::SCROLLBAR_HIT;

impl DiffHScroll {
    /// 换成各段共用的范围 `max`；段在 `top`（吸顶段头的底边）以下露出的部分矮于命中区时这一栏
    /// 没有滚动条，不画也不能点。
    pub(crate) fn shared(mut self, max: f32, top: f32) -> Self {
        self.max = max;
        let shown = |r: &Rect| r.bottom() - r.y.max(top) >= SCROLLBAR_HIT;
        self.tracks = self.tracks.map(|track| track.filter(shown));
        self
    }
}

impl App {
    /// 某一段换进「未提交的更改」期间，把 `bars` 换成各段共用的范围和这一段上一帧画出的轨道；
    /// 不在该标签时原样返回。
    pub(crate) fn combined_hscroll(&self, mut bars: DiffHScroll) -> DiffHScroll {
        let (Some(max), Some(tab)) = (self.combined_max_scroll_x(), self.combined_tab()) else {
            return bars;
        };
        let id = self.combined_inside_id();
        let drawn = (tab.section_bars.iter()).find(|(at, _)| Some(*at) == id);
        bars.max = max;
        bars.tracks = drawn.map_or([None; 2], |(_, tracks)| *tracks);
        bars
    }

    /// 「未提交的更改」各段共用的最大横向滚动量（逻辑像素），取显示差异的各段中最大的；某一段
    /// 换进标签期间同样适用。当前标签不是它时为 `None`。
    pub(crate) fn combined_max_scroll_x(&self) -> Option<f32> {
        let tab = self.combined_tab()?;
        let doc = self.editor.active().filter(|d| d.id == tab.doc)?;
        let inside = tab.inside.and(doc.diff.as_deref());
        let shown = tab
            .sections
            .iter()
            .filter_map(|s| match (s.folded, &s.body) {
                (false, Body::Ready(view)) => Some(&**view),
                _ => None,
            });
        let (cell, tab_width) = (self.metrics.cell, self.editor.active_tab_width());
        // 换进来的一段与整个标签同宽，按当前的编辑区排版即可。
        let max = shown.chain(inside).map(|view| {
            let parts = self.diff_parts(view);
            DiffHScroll::of(&parts, view, cell, tab_width).max
        });
        Some(max.fold(0.0, f32::max))
    }
}
