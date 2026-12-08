# Agent System Prompt Rules: Preventing Long-File Truncation & Coordinate Overthinking

Append the bullet below to your coding agent's global instructions (`AGENTS.md`, `CLAUDE.md`, or system prompt) when driving reasoning models like Qwen4-35B-A3B:

## 中文版

- 生成大型单文件（HTML/SVG/动画/前端页面等）时：重复几何元素（辐条、粒子、建筑、序列帧等）优先用 JS 循环或参数化代码生成，不在思考区手算大量静态坐标；预计超过约 400 行时优先先 `write` 主体骨架再分块 `edit` 补全，避免单次工具调用因输出上限截断而整段作废。

## English Version

- When generating large single-file outputs (HTML/SVG animations, rich frontend pages, etc.): generate repetitive geometric elements (spokes, particles, buildings, animation frames) procedurally via JS loops/math rather than hand-computing static coordinates inside thinking blocks. If a file is expected to exceed ~400 lines, `write` the core skeleton first and incrementally `edit` in sections so a single tool call is never truncated mid-JSON.
