# Setup checklist

**Settings > Setup** lists what this device needs before rules can work. Each step shows a tick when done, one action button, or a red mark when something broke. Only the next unfinished step gets the large button. Until every step is done, the Focus screen shows **Finish setup · N of M done**. The header shows **Finish setup**, or **Needs attention** when a step is broken, and **Tracking on** once everything is done.

- **Activity tracking:** on, off, or stopped. Stopped means an error, a missing permission, or, on Android, a background service that stopped. **Turn on** or **Fix** opens the tracking disclosure, then Android's Usage access and notification prompts.
- **App blocking on Android:** whether Display over other apps is allowed. **Set up** explains the permission and opens Android's list, where the person taps Grindset.
- **App blocking on Windows:** whether foreground monitoring runs while tracking is on.
- **Browser extension on Windows:** connected when a signed-in policy request arrived in the last 75 seconds. A closed or sleeping browser may show as not connected. **Pair** opens browser pairing.
- **Rules:** rules with sources for this platform and a focus block, a daily limit or a schedule. **Add rule** opens Rules.

The refresh button reads the native collector status again and turns nothing on. A done step means its requirement is met. It does not mean every app or window will be blocked, because the operating system can still stop Grindset in the background.
