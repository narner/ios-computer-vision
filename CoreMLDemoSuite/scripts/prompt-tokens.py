"""Print CLIP token IDs for this demo's fixed ASCII prompts (not embeddings).

Download vocab.json and merges.txt from openai/clip-vit-base-patch32 revision
3d74acf9a28c67741b2f4f2ea7635f0aaf6f0268, then pass that folder as argv[1].
The app runs the downloaded text encoder on these IDs on-device at launch.
This intentionally only handles the lowercase ASCII words used below.
"""
import json
import pathlib
import sys

root = pathlib.Path(sys.argv[1])
vocab = json.loads((root / "vocab.json").read_text())
ranks = {tuple(line.split()): i for i, line in
         enumerate((root / "merges.txt").read_text().splitlines()[1:]) if line}
prompts = ["a pink flower", "a person walking in a forest", "a person doing jumping jacks"]
for prompt in prompts:
    ids = [49406]
    for token in prompt.split():
        assert token.isascii() and token.isalpha() and token.islower()
        pieces = list(token[:-1]) + [token[-1] + "</w>"]
        while len(pieces) > 1:
            pairs = list(zip(pieces, pieces[1:]))
            pair = min(pairs, key=lambda p: ranks.get(p, float("inf")))
            if pair not in ranks:
                break
            merged, i = [], 0
            while i < len(pieces):
                if i + 1 < len(pieces) and (pieces[i], pieces[i + 1]) == pair:
                    merged.append(pieces[i] + pieces[i + 1]); i += 2
                else:
                    merged.append(pieces[i]); i += 1
            pieces = merged
        ids.extend(vocab[piece] for piece in pieces)
    ids.append(49407)
    print(prompt, ids)
