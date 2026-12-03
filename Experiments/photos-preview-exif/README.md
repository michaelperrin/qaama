# Camera settings of a Photos library without downloading

Command-line prototype written on 3 December 2026 to check whether the camera settings that EXIF
filters need (camera, lens, aperture, shutter speed, ISO) can be read for the photos of a Photos
library whose originals are in iCloud (optimized storage), from what Photos keeps on this Mac.
Not part of the app.

## Build and run

```sh
./build.sh
open -W -n --stdout "$PWD/build/run.txt" build/PhotosPreviewExifProbe.app --args --count 300 [--verbose]
```

The bundle is sandboxed with Qaama's Photos entitlement and asks for Photos access the first time.
It takes `--count` photos spread evenly over the library's dates and asks each one, network access
forbidden everywhere:

- `PHImageManager.requestImageDataAndOrientation`, current version in fast and high quality, and
  the original;
- `PHAssetResourceManager.requestData` on each resource, stopped after the first chunk.

## Results

Measured on a library of 74,334 photos in optimized storage, 300 photos sampled, macOS 27.2.

- **No local preview with metadata.** Every data request asks for a full-size file: when the
  original is in iCloud, all of them fail with `PHPhotosErrorDomain` 3164 (network access
  required), the fast format included. The previews Photos keeps on disk are only handed over as
  decoded images (`requestImage`), without their header. Nothing was downloaded: the resource
  requests report a progress of 0 then 0.5 and end on that error.
- **Originals on disk: 95 of 300 (32 %)**, 205 in iCloud. Where the original is there, the header
  has the exposure values for 92 and a lens for 91 (screenshots and scans have none).
- **Reading a header from a resource**: the first chunk (about 1 MB) comes in 1 ms (median, files
  already in the disk cache), and holds the exposure values in 88 of the 92 cases. Asking for the
  whole image data takes 3 to 5 ms (median) for 4 MB.
- `PHAsset.contentType` (public since macOS 26) gives the type of every photo without a request.

## What it means for EXIF filters on Photos

A full index is impossible without downloading. A partial one can be built without: a background
pass over the library reads the headers of the originals already on disk (about a third here), and
the editor adds each photo it opens. The filter then covers those photos only and must say so.
