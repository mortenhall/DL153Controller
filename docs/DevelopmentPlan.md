# Copilot milestones
1. Build the offline Preamps view using the reference. Extract channel model, implement relative links and simulated meters. Add unit tests for offsets, both limits, Option override and bank isolation.
2. Build I/O Setup and JSON persistence. Test round trips, malformed files, duplicate links and zero sends on open.
3. Build Meters, snapshot compare and safes. Test peak expiry, individual resets and recall exclusions.
4. Implement OSC codec and read-only discovery, status, mapping and metering. Test with recorded or synthetic packets, including stale data. Verify hardware separately.
5. Enable deliberate live changes only after bench verification. Test loss of connection, no replay on reconnect and partial linked writes. Check phantom separately with suitable test equipment.
