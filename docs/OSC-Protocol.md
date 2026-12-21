# OSC notes for hardware validation
Reference https://tostibroeders.nl/wp-content/uploads/2020/02/X32-OSC.pdf (unofficial). UDP 10023. Query with no value arguments using the same socket for replies. Verify model and firmware before enabling control.
- Assuming each box starts at AES50 slot 1, use /headamp/NNN/gain and /headamp/NNN/phantom. A = 032–047, B = 080–095. Phantom int32 0/1. Candidate normalized float gain (dB + 12)/72. Verify readback, endpoints and DL153 analog 2.5 dB steps vs X32 nominal 0.5 dB resolution. Simulator values are illustrative.
- /ch/01/config/name, color, icon and source through channel 32. Names up to 12 characters. Resolve source via active input patch including User In. Inspect /config/routing/CARD, AES50A and AES50B block assignments.
- /meters/4 reports mixer inputs and outputs, not guaranteed physical sockets. Verify each tap using isolated signal, especially direct MADI returns. Show unavailable when no verified match. Never repatch to get meters.
- Probe /-stat/aes50/state and /-stat/aes50/A and B. Verify model detection and clock reporting. OSC connectivity alone does not establish stagebox health.
