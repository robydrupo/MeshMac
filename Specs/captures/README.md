# Verification logs

Evidence that the codec's frame layouts match the real radio. **Verdicts only, never frame contents**:
no data about other nodes and no name or key of my own radio is ever written here (see `../README.md`, "Oracle").

Listen only (no transmission):
```
meshcore-cli-swift verify --device MeshCore-Base --out Specs/captures/YYYY-MM-DD-verify.log [--seconds N]
```

Outgoing command, only with my explicit go (transmits):
```
meshcore-cli-swift verify-send <command> --device MeshCore-Base --out Specs/captures/YYYY-MM-DD-<what>.log
```

Format, one line per frame or check:
```
<ms since start>  <app→radio | radio→app>  <frame type>  <length> bytes  <verdict>
```
e.g. `14231  radio→app  CONTACT (0x03)  148 bytes  decoded OK`

I review them before committing. A frame type is "confirmed on radio" in `codec/frames.md` once a log shows it decoded OK.
