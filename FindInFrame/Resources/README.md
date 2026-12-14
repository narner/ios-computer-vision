MobileSAM's two Core ML packages and prompt-encoder JSON live in `MobileSAM/`.
Run `../Scripts/prepare-model.sh` to download the pinned conversion (~24 MB).
Xcode compiles the packages into `.mlmodelc` resources when building the app.
Model weights and download metadata are excluded from Git.
