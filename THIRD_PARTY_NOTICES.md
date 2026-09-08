# Third-party notices

MeetingAssist includes a vendored copy of [FluidAudio](https://github.com/FluidInference/FluidAudio)
in `Vendor/FluidAudio`. Its source and license notices are retained in that directory.

| Component | License notice |
| --- | --- |
| FluidAudio | [Apache License 2.0](Vendor/FluidAudio/LICENSE) |
| fastcluster | [BSD-style license](Vendor/FluidAudio/ThirdPartyLicenses/fastcluster-LICENSE.md) |
| VBx components in FluidAudio | [Apache License 2.0](Vendor/FluidAudio/ThirdPartyLicenses/vbx-LICENSE.md) |

The application bundle contains `FluidAudio-LICENSE.txt`, `THIRD_PARTY_NOTICES.md`,
and the upstream notices in `Contents/Resources/ThirdPartyLicenses`.

NVIDIA Parakeet model files are distributed separately and are not included in this
repository or the application archive. The settings downloader obtains the
[Core ML conversion published by FluidInference](https://huggingface.co/FluidInference/parakeet-tdt-0.6b-v3-coreml).
Refer to that model card and the [original NVIDIA model](https://huggingface.co/nvidia/parakeet-tdt-0.6b-v3)
for model attribution and license terms.
