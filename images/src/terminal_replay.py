#!/usr/bin/env python3
"""Render try-it-transcript.jsonl as an animated terminal GIF: images/try-it-local.gif.

The transcript holds real commands and their real output from one run of TRY-IT.md, trimmed to
the lines that matter. This script only replays it: commands are typed at a steady pace, output
appears after each, and the footer says it is a replay. Frames are deterministic: the page exposes
render(t), and each frame sets an exact time before it is captured (as pipeline_anim does).

    python3 images/src/terminal_replay.py            # needs Playwright and gifski
"""
from __future__ import annotations

import html
import json
import shutil
import subprocess
import sys
import tempfile
from pathlib import Path

HERE = Path(__file__).resolve().parent
TRANSCRIPT = HERE / "try-it-transcript.jsonl"
OUT = HERE.parent / "try-it-local.gif"
FPS = 10
TYPE_CPS = 38          # characters typed per second
AFTER_CMD = 0.35       # pause between Enter and the output
HOLD_OUT = 1.1         # seconds an output stays before the next command, plus per extra line
HOLD_NOTE = 0.7
END_HOLD = 3.5


def timeline(events: list[dict]) -> tuple[list[dict], float]:
    t, out = 0.6, []
    for e in events:
        if e["kind"] == "note":
            out.append({"t": t, "kind": "note", "text": e["text"], "dur": 0})
            t += HOLD_NOTE
        elif e["kind"] == "cmd":
            dur = len(e["text"]) / TYPE_CPS
            out.append({"t": t, "kind": "cmd", "text": e["text"], "dur": dur})
            t += dur + AFTER_CMD
        else:
            out.append({"t": t, "kind": "out", "text": e["text"], "dur": 0})
            t += HOLD_OUT + 0.25 * e["text"].count("\n")
    return out, t + END_HOLD


def page(steps: list[dict], end: float, version: str) -> str:
    data = json.dumps(steps)
    footer_left = html.escape(f"Real commands and output, AWS Emulator {version} on a laptop. Replayed and sped up.")
    return f"""<!DOCTYPE html><html><head><meta charset="utf-8"><style>
html,body{{margin:0;background:#e9edf2;font-family:Helvetica,Arial,sans-serif}}
#win{{position:absolute;left:28px;top:22px;width:1224px;height:636px;background:#0f172a;border-radius:10px;
  box-shadow:0 6px 24px rgba(0,0,0,.25);overflow:hidden}}
#bar{{height:34px;background:#1e293b;display:flex;align-items:center;padding-left:14px;gap:8px}}
.dot{{width:12px;height:12px;border-radius:50%}}
#title{{color:#94a3b8;font-size:14px;margin-left:14px}}
#term{{position:absolute;top:34px;bottom:0;left:0;right:0;padding:12px 18px;overflow:hidden;
  font-family:Menlo,Monaco,monospace;font-size:17px;line-height:25px;color:#e2e8f0;white-space:pre-wrap}}
.p{{color:#4ade80}} .note{{color:#94a3b8}} .out{{color:#cbd5e1}} .fail{{color:#fca5a5}} .good{{color:#86efac}}
.cur{{background:#e2e8f0;color:#0f172a}}
#foot{{position:absolute;left:28px;right:28px;top:672px;display:flex;justify-content:space-between;
  font-size:15px;color:#475569}}
</style></head><body>
<div id="win"><div id="bar"><span class="dot" style="background:#f87171"></span><span class="dot" style="background:#fbbf24"></span>
<span class="dot" style="background:#4ade80"></span><span id="title">developer laptop: try-it, no AWS account</span></div>
<div id="term"></div></div>
<div id="foot"><span>{footer_left}</span><span>Vibhu Bhatnagar</span></div>
<script>
const S={data}; const END={end:.2f};
function esc(s){{return s.replace(/&/g,'&amp;').replace(/</g,'&lt;')}}
function cls(line){{ if(/^(FAIL|drift:)/.test(line)) return 'fail';
  if(/^(PASS|Apply complete|Destroy complete|no drift|000000000000|Terraform has been)/.test(line)||/ 0 failures/.test(line)) return 'good';
  return 'out'; }}
window.render=function(t){{
  let h='';
  for(const s of S){{ if(t<s.t) break;
    if(s.kind==='note') h+='<span class="note">'+esc(s.text)+'</span>\\n';
    else if(s.kind==='cmd'){{ const n=Math.min(s.text.length, Math.floor((t-s.t)*{TYPE_CPS}));
      const done=n>=s.text.length && t>=s.t+s.dur;
      h+='<span class="p">$ </span>'+esc(s.text.slice(0,n))+(done?'':'<span class="cur"> </span>')+'\\n'; }}
    else for(const line of s.text.split('\\n')) h+='<span class="'+cls(line)+'">'+esc(line)+'</span>\\n';
  }}
  const el=document.getElementById('term'); el.innerHTML=h; el.scrollTop=el.scrollHeight;
}};
window.END=END;
</script></body></html>"""


def main() -> int:
    events = [json.loads(line) for line in TRANSCRIPT.read_text().splitlines() if line.strip()]
    first_out = next(e["text"] for e in events if e["kind"] == "out")
    version = "v" + first_out.split("Version: ")[1].split()[0] if "Version: " in first_out else "(latest)"
    steps, end = timeline(events)
    work = Path(tempfile.mkdtemp())
    (work / "replay.html").write_text(page(steps, end, version))
    from playwright.sync_api import sync_playwright

    with sync_playwright() as p:
        try:
            b = p.chromium.launch()
        except Exception:
            # Playwright's own build goes missing after an upgrade; installed Chrome renders the same.
            b = p.chromium.launch(channel="chrome")
        pg = b.new_page(viewport={"width": 1280, "height": 720}, device_scale_factor=1)
        pg.goto((work / "replay.html").as_uri())
        n = int(end * FPS)
        for i in range(n + 1):
            pg.evaluate(f"render({i / FPS})")
            pg.screenshot(path=str(work / f"{i:05d}.png"))
        b.close()
    frames = sorted(str(f) for f in work.glob("*.png"))
    subprocess.run(["gifski", "--fps", str(FPS), "--width", "1280", "-o", str(OUT), *frames],
                   check=True, capture_output=True)
    shutil.rmtree(work)
    print(f"wrote {OUT} ({len(frames)} frames, {end:.1f} s, {version})")
    return 0


if __name__ == "__main__":
    sys.exit(main())
