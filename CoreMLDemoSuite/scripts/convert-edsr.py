"""Convert the pinned eugenesiow/edsr-base 2x checkpoint; no training or remote code.

Architecture matches super-image EDSR (Apache-2.0). Its forward path intentionally
does not apply the checkpoint's mean-shift layers; ImageLoader uses RGB / 255.
See Models/README.md for upstream sources and license information.
"""
from pathlib import Path
import coremltools as ct
import numpy as np
import torch
from torch import nn
from PIL import Image

ROOT = Path(__file__).resolve().parents[1]


class Residual(nn.Module):
    def __init__(self):
        super().__init__()
        self.body = nn.Sequential(nn.Conv2d(64, 64, 3, padding=1), nn.ReLU(),
                                  nn.Conv2d(64, 64, 3, padding=1))

    def forward(self, value):
        return value + self.body(value)


class EDSR(nn.Module):
    def __init__(self):
        super().__init__()
        self.head = nn.Sequential(nn.Conv2d(3, 64, 3, padding=1))
        self.body = nn.Sequential(*[Residual() for _ in range(16)],
                                  nn.Conv2d(64, 64, 3, padding=1))
        self.tail = nn.Sequential(nn.Sequential(nn.Conv2d(64, 256, 3, padding=1),
                                               nn.PixelShuffle(2)),
                                  nn.Conv2d(64, 3, 3, padding=1))

    def forward(self, value):
        head = self.head(value)
        return (self.tail(head + self.body(head)) * 255).clamp(0, 255)


model = EDSR().eval()
checkpoint = torch.load(ROOT / 'Models/Checkpoints/pytorch_model_2x.pt',
                        map_location='cpu', weights_only=True)
weights = {key.removeprefix('module.'): value for key, value in checkpoint.items()}
# These unused layers are stored by upstream but not called in its forward method.
weights = {key: value for key, value in weights.items()
           if not key.startswith(('sub_mean.', 'add_mean.'))}
model.load_state_dict(weights, strict=True)
torch.manual_seed(42)
example = torch.rand(1, 3, 256, 144)
with torch.no_grad():
    traced = torch.jit.trace(model, example)
converted = ct.convert(traced, minimum_deployment_target=ct.target.iOS18,
                       inputs=[ct.ImageType(name='image', shape=example.shape,
                                            scale=1 / 255, color_layout=ct.colorlayout.RGB)],
                       outputs=[ct.ImageType(name='enhanced', color_layout=ct.colorlayout.RGB)],
                       compute_precision=ct.precision.FLOAT16)
converted.short_description = 'EDSR base 2x, portrait 144x256 to 288x512; live demo conversion'
converted.author = 'Eugene Siow; EDSR architecture by Lim et al.; demo conversion by Nick Arner'
converted.license = 'Apache-2.0 (upstream model card); see Models/README.md'
destination = ROOT / 'Models/SuperResolution/EDSR2x.mlpackage'
destination.parent.mkdir(parents=True, exist_ok=True)
converted.save(str(destination))
# Verify the serialized Core ML model, including RGB normalization/output scaling.
pixels = np.random.default_rng(42).integers(0, 256, (256, 144, 3), dtype=np.uint8)
image = Image.fromarray(pixels)
tensor = torch.from_numpy(pixels.copy()).permute(2, 0, 1).unsqueeze(0).float() / 255
with torch.no_grad():
    reference = model(tensor)[0].permute(1, 2, 0).numpy()
actual = np.asarray(ct.models.MLModel(str(destination)).predict({'image': image})['enhanced'].convert('RGB'))
mae = float(np.abs(reference - actual.astype(np.float32)).mean())
assert actual.shape == (512, 288, 3), actual.shape
assert mae < 2.0, f'Core ML conversion mismatch: {mae}'
print(f'Saved {destination}; PyTorch/Core ML mean absolute error: {mae:.4f}/255')
