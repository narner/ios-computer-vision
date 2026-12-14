# Video inputs

The four input videos are included in this directory and stored with Git LFS; run `git lfs pull` after cloning. Each is prepared Pexels footage credited in [SOURCES.md](SOURCES.md):

| Filename | Demo | Recommended input |
|---|---|---|
| `ocr.mp4` | Text recognition | Readable street signs or printed text |
| `codes.mp4` | QR detection | A large, sharp, unobstructed QR code |
| `pose.mp4` | Body pose | A person exercising, full body visible |
| `segmentation.mp4` | Person segmentation | The same person footage for a direct comparison |

To use different footage, replace a file with one of the same name. The included clips keep their Pexels license; the repository's MIT license covers code, not these assets.

Use upright portrait H.264 MP4 files, preferably at least 12 seconds. Pose and segmentation should use matching footage if recording synchronized comparisons. Keep codes readable at the model input resolution. The current Pexels parcel QR candidate does not decode using the Simulator's legacy barcode request; use a physical iPhone or another QR input.

The project already references these exact filenames; no project regeneration is necessary when replacing them. Missing files cause an Xcode resource-copy error; an app built without media cannot demonstrate recognition.
