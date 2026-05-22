#!/usr/bin/env python3
"""
命令行工具 - 直接识别音频文件
用法:
    python transcribe.py audio/20260404-1346.m4a
    python transcribe.py audio/20260404-1346.m4a --num_speakers 5
    python transcribe.py audio/20260404-1346.m4a --output result.json
"""
import argparse
import json
import sys
import time

from funasr import AutoModel

import config


def main():
    parser = argparse.ArgumentParser(description="会议语音识别 + 说话人分离")
    parser.add_argument("input", help="音频文件路径")
    parser.add_argument("--num_speakers", type=int, default=None, help="说话人数量（不填自动检测）")
    parser.add_argument("--output", "-o", type=str, default=None, help="输出 JSON 文件路径")
    parser.add_argument("--device", type=str, default=config.DEVICE, help="设备: cpu / cuda:0")
    args = parser.parse_args()

    print(f"加载模型...")
    model = AutoModel(
        model=config.ASR_MODEL,
        vad_model=config.VAD_MODEL,
        punc_model=config.PUNC_MODEL,
        spk_model=config.SPK_MODEL,
        device=args.device,
        disable_update=True,
    )

    print(f"识别中: {args.input}")
    start = time.time()

    kwargs = {"input": args.input, "batch_size_s": config.BATCH_SIZE_S}
    if args.num_speakers:
        kwargs["spk_kwargs"] = {"num_speakers": args.num_speakers}

    results = model.generate(**kwargs)
    elapsed = time.time() - start

    # 解析结果
    segments = []
    full_text_parts = []
    for r in results:
        full_text_parts.append(r.get("text", ""))
        for s in r.get("sentence_info", []):
            segments.append({
                "speaker": f"speaker_{s.get('spk', 0)}",
                "start": round(s.get("start", 0) / 1000, 2),
                "end": round(s.get("end", 0) / 1000, 2),
                "text": s.get("text", ""),
            })

    full_text = "".join(full_text_parts)
    duration = max((seg["end"] for seg in segments), default=0.0)
    speakers = sorted(set(seg["speaker"] for seg in segments))

    # 打印结果
    print(f"\n{'='*60}")
    print(f"音频时长: {duration:.1f}s | 识别耗时: {elapsed:.1f}s | 说话人: {len(speakers)}个")
    print(f"{'='*60}\n")

    for seg in segments:
        print(f"[{seg['start']:>7.1f}s - {seg['end']:>7.1f}s] {seg['speaker']}: {seg['text']}")

    print(f"\n{'='*60}")
    print(f"完整文本:\n{full_text}")

    # 输出 JSON
    if args.output:
        output_data = {
            "input": args.input,
            "duration": duration,
            "num_speakers": len(speakers),
            "speakers": speakers,
            "text": full_text,
            "segments": segments,
        }
        with open(args.output, "w", encoding="utf-8") as f:
            json.dump(output_data, f, ensure_ascii=False, indent=2)
        print(f"\n结果已保存: {args.output}")


if __name__ == "__main__":
    main()
