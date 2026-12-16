Place the official Amazon Photos Windows installer here as:

  AmazonPhotosSetup.exe

It is not committed to this repository (copyrighted and versioned by Amazon).
The compose file mounts this directory read-only at /winapps in the container.
The first-boot installer script uses /winapps/AmazonPhotosSetup.exe, which
downloads and installs the actual app and its WebView2 runtime.
