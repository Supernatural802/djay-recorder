# djay Recorder

Records the master output of djay Pro 6 on this Mac. Built for a Pioneer DDJ-FLX10: master is channels 1–2, headphone cue is channels 3–4, and only the master pair is written to disk.

## Formats

- WAV, 24-bit PCM
- MP3, 320 kbps CBR

Recordings are saved to `~/Music/djay Recorder`.

## Run

```bash
./Scripts/build.sh
open "build/djay Recorder.app"
```

On first record, allow **Screen & System Audio Recording** for djay Recorder.

MP3 export uses LAME (`/opt/homebrew/bin/lame`).

## FLX10 setup in djay Pro

1. Connect and power on the FLX10.
2. In djay Pro, open **Settings › Audio Devices**.
3. Keep **Mixer mode** on **Internal**.
4. Confirm **Main output** is FLX10 channels 1–2 and **Pre-Cueing** is channels 3–4.
5. If routing looks wrong, use **Reset to Defaults**.
