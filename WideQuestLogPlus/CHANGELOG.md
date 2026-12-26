# WideQuestLogPlus

## [v1.2.1](https://github.com/DustinChecketts/WideQuestLogPlus/tree/v1.2.1) (2026-11-16)
[Full Changelog](https://github.com/DustinChecketts/WideQuestLogPlus/compare/v1.2.0...v1.2.1) [Previous Releases](https://github.com/DustinChecketts/WideQuestLogPlus/releases)

- Revise acknowledgements and fix typo in README  
    Updated the acknowledgement section for clarity and corrected a typo.  
- Prepare WideQuestLogPlus 1.2.1 release notes (#34)  
    * Document 1.2.1 release improvements in CHANGELOG.md  
    * Document 1.2.1 release improvements in README.md  
    * Show full Rewards option only on WoW Forever  
    * Clarify Forever rewards option label  
    * Keep rewards bottom-aligned for short Forever quests  
    * Remove excess scroll space below flowing quest rewards  
- RC: Forever native parchment and independent quest-details renderer (#33)  
    * Add shared quest level and quest ID settings panel  
    * Load shared options before client renderers  
    * Support level visibility and remove objective leading spaces  
    * Align quest titles with zone headings  
    * Adjust Forever quest ID visibility, reward alignment, and live refresh  
    * Apply quest level and ID preferences to native Classic UI  
    * Refine Forever objective columns, reward values, and quest ID placement  
    * Centralize objective and reward alignment measurements  
    * Reset shared objective anchors before each quest detail render  
    * Avoid shifting Blizzard objective anchor chain; draw aligned text overlays  
    * Prototype independent Forever quest details renderer  
    * Load independent Forever detail renderer  
    * Switch Forever right pane to independent rendering prototype  
    * Reuse reward label and clear auxiliary text between quest renders  
    * Use native reward item buttons, quest-scoped choice counts, and overlay quest ID  
    * Add read-only reward diagnostics to investigate missing Forever reward data  
    * Match native objective counter order and avoid empty reward label on XP-only quests  
    * Prototype fixed reward shelf separate from scroll content  
    * Correct footer texture paths and safely resize detail scroll viewport  
    * Remove obsolete inline reward layout and retain item rewards in scroll area  
    * Read XP and money for every selected quest; keep reward footer above scroll content  
    * Guard coin formatting so XP and money reward shelf always renders  
    * Unify Forever reward choices, guaranteed items, XP and money in adaptive fixed footer  
    * Fix quest scroll reset, quest ID anchor, reward card text and texture paths  
    * Compact Forever rewards, constrain labels and add XP and coin card icons  
    * Add persistent Always Show Full Rewards option, enabled by default  
    * Support fixed or scrollable rewards with one shared reward renderer  
    * Pass measured quest content height explicitly to scrollable reward layout  
    * Fix out-of-scope height reference in scrolling rewards anchor  
    * Refine Forever quest ID and reward shelf typography, scale and bronze styling  
    * Refine Forever rewards with full-width native overlay and borderless XP cards  
    * Match native quest rewards overlay, heading, tan text and item quality borders  
    * Match native reward text colors and control heights; remove incorrect circular quality ring  
    * Use native Forever quest reward atlases and item reward template  
    * Match native reward name sizes, lower footer edge and quest tag artwork  
    * Anchor quest type icon independently of title text  
    * Fix quest paragraph indentation and use native reward name art geometry  
    * Match item and XP reward name-frame heights using native artwork  
    * Align XP reward text background with native item reward name frames  
    * Fine-tune XP reward background alignment without moving its text  
    * Format Forever quest money as native coin denominations and align XP background  
    * Correct Lua escaping for native coin icon texture paths  
    * Allow native reward item names to use available text width  
    * Tighten Forever reward row spacing and footer bottom padding  
    * Consolidate native-art diagnostic and footer fix; tighten rewards spacing toward Blizzard  
    * Refine reward label gutters to more closely match native vertical rhythm  
    * Soften fixed Rewards transition with a viewport-anchored parchment fade  
    * Revert mismatched solid-color text fade pending native-compatible masking  
    * Extend description viewport beneath native reward header to conceal clipping seam  
    * Align reward label paragraph spacing and first-row offset with native quest details  
    * Center quest tag icon vertically against title text  
    * Use Forever native quest-details parchment atlas with bundled art fallback  
    * Restore native reward-value font and tighten quest tag title spacing  
    * Add subtle four-sided parchment edge vignette behind quest details  
    * Correct vignette edge anchors to fixed-width strips  
    * Apply Arial Narrow only to XP reward amounts; preserve native coin font  
    * Extend four-edge vignette over entire right quest details and Rewards pane  
    * Add reversible four-edge vignette diagnostic with color-coded overlay  
    * Force diagnostic vignette to tooltip strata for occlusion test  
    * Increase four-edge parchment vignette contrast while retaining its geometry  
    * Sharpen right-pane vignette to 60 percent opacity over 12px edges  
    * Use neutral near-black 9px vignette across right details pane  
    * Make /wqlpvignette a true custom-overlay visibility toggle  
    * Remove experimental vignette and diagnostic toggle for native-art RC  
    * Match Blizzard reward usability tint using native quest reward API  