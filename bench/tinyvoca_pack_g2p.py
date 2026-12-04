"""Re-pack dizione's g2p.npz as raw float32 for the Swift port (Aethera/Speech/Dizione/G2P.swift).

    bench/.venv/bin/python -I bench/tinyvoca_pack_g2p.py models/tiny-voca/phonemizer

Writes g2p.bin (every array, little-endian float32, C order, one after another) and g2p.index.json
({name: {"offset": float index, "shape": [...]}}). Values are copied bit for bit (the npz is float32 already).
"""

import json
import sys
from pathlib import Path

import numpy as np


def main(directory):
    directory = Path(directory)
    index, offset = {}, 0
    with np.load(directory / "g2p.npz") as arrays, open(directory / "g2p.bin.part", "wb") as out:
        for name in sorted(arrays.files):
            value = arrays[name]
            if value.dtype != np.float32:
                raise SystemExit(f"{name}: expected float32, got {value.dtype}")
            data = np.ascontiguousarray(value, dtype="<f4")
            out.write(data.tobytes())
            index[name] = {"offset": offset, "shape": list(value.shape)}
            offset += data.size
    (directory / "g2p.bin.part").rename(directory / "g2p.bin")
    (directory / "g2p.index.json").write_text(json.dumps(index, indent=1, sort_keys=True), encoding="utf-8")
    print(f"g2p: {len(index)} arrays, {offset} floats")


if __name__ == "__main__":
    main(sys.argv[1])
