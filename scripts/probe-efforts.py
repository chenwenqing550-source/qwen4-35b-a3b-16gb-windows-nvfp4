"""Verify native Qwen4 reasoning effort levels (high / xhigh / low / medium alias) and max_tokens=65536.

Bypasses Windows system proxy (trust_env=False equivalent via empty ProxyHandler).
Usage:
    set BASALT_API_KEY=<your-key>
    python scripts/probe-efforts.py --url http://127.0.0.1:18204/v1 --model qwen4-35b-a3b-heretic-nvfp4-dq8-512k
"""
import argparse
import json
import os
import sys
import urllib.error
import urllib.request


def main() -> int:
    ap = argparse.ArgumentParser(description=__doc__)
    ap.add_argument("--url", default="http://127.0.0.1:18204/v1")
    ap.add_argument("--model", default="qwen4-35b-a3b-heretic-nvfp4-dq8-512k")
    ap.add_argument("--max-tokens", type=int, default=65536)
    ap.add_argument("--api-key", default=os.environ.get("BASALT_API_KEY", ""))
    args = ap.parse_args()

    opener = urllib.request.build_opener(urllib.request.ProxyHandler({}))
    endpoint = args.url.rstrip("/") + "/chat/completions"
    headers = {"Content-Type": "application/json"}
    if args.api_key:
        headers["Authorization"] = f"Bearer {args.api_key}"

    ok = True
    for effort in ("high", "xhigh", "low", "medium"):
        payload = {
            "model": args.model,
            "messages": [{"role": "user", "content": "What is 2 + 3? Reply with only a single digit."}],
            "max_tokens": args.max_tokens,
            "reasoning_effort": effort,
            "temperature": 0.0,
        }
        req = urllib.request.Request(
            endpoint,
            data=json.dumps(payload).encode("utf-8"),
            headers=headers,
            method="POST",
        )
        try:
            with opener.open(req, timeout=60) as resp:
                data = json.loads(resp.read().decode("utf-8"))
                msg = data["choices"][0]["message"]
                reasoning = msg.get("reasoning_content") or msg.get("reasoning") or ""
                print(
                    f"effort={effort:6s} HTTP 200 | reply={msg.get('content', '').strip()!r} "
                    f"| reasoning_chars={len(reasoning):4d} "
                    f"| finish={data['choices'][0].get('finish_reason')} "
                    f"| usage={data.get('usage')}"
                )
        except urllib.error.HTTPError as e:
            ok = False
            body = e.read().decode("utf-8", errors="replace")
            print(f"effort={effort:6s} HTTP {e.code} | {body}")
    return 0 if ok else 1


if __name__ == "__main__":
    sys.exit(main())
