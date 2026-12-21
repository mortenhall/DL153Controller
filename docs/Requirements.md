# DL153 Controller
The Mac controls X32 Core over Ethernet. Audio runs DL153 ↔ AES50 ↔ X32 Core ↔ X-MADI ↔ DiGiGrid MGB ↔ SoundGrid/LV1. One DL153 on A, optional second on B. Each has 16 inputs and 8 outputs. No audio processing, mixing, polarity, trim or mic/line switch.
## Preamps
Use Mockups/Preamps.png. A, B or both rows. Channel number, name, color, 48 V (one-second deliberate hold), peak, vertical gain fader, slim continuous meter, numeric dB and ± controls. Allow direct entry, scroll and drag. Global and individual locks. Always-on-top option.
Link adjacent inputs on the same box, including even/odd pairs. Highlight both blue. Link/unlink leaves gains unchanged. Apply identical dB delta limited by BOTH channels' headroom. Option-drag adjusts one and establishes new offset. Never link phantom or meters. External changes refresh state without outbound writes.
## Meters
Mockups/Meters.png. 16+8 per row, expand single box, optional separate window. Black above signal. Fixed color zones green below -18, yellow to -6, orange to -1, red to 0 dBFS. Fast attack, smooth decay, peak marker and numeric hold 1/3/5 s or infinite. Latched clip, individual and global reset. Distinguish unknown from silence.
## I/O Setup
Mockups/IOSetup.png. Names and colors for inputs and outputs, stereo pairs, paste from spreadsheets. Read-only route overview. Preview import of mapped X32 names/colors, skip blanks, flag ambiguous mappings. Optional explicit name export with truncation preview. New/Open/Recent/Save/Save As for versioned JSON covering both boxes. Store connection preferences separately.
## Snapshots and settings
Capture confirmed gain and phantom. Compare current and saved state per channel. Select channels and fields, respect gain and phantom safes, default phantom off in recall selection. Require confirmation and report partial results. Show connection, clock, AES50 A/B health separately. Manual IP, interface choice, discovery, reconnect. Keep unknown states explicit.
