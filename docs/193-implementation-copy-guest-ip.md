# Copy a reported guest IP address

In VirtHelm 0.1.150, use the copy icon beside one reported address in
**Guest → Overview → Guest IP addresses**. It copies only the numeric
IPv4 or IPv6 literal, not the network prefix, guest, interface, or token.

Copy needs a visible, current observation and an explicit tap. No copy is
triggered by loading or refreshing the page, and expired observations
cannot be copied. Android refuses the write if the activity lacks window
focus or screen capture protection is enabled. The native bridge validates
numeric address syntax without DNS. It never reads or clears the clipboard.

The guest address is not persisted by VirtHelm. Once copied, it is in
Android's system clipboard and can be pasted elsewhere. Android's
[sensitive-content flag](https://developer.android.com/develop/ui/views/touch-and-input/copy-paste)
asks Android 13 and newer to hide the address in its preview. This flag does
not secure the clipboard against other clipboard consumers. Older Android
versions receive generic in-app feedback. No new network requests or
permissions, and no clipboard changes outside this explicit action.

The QEMU and LXC widget paths check exact data, no eager copy, stale-action
rejection, and large text. Generated-runner checks verify Android guards
and preview redaction wiring. Physical clipboard behavior across Android
and keyboard variants, TalkBack, and live Proxmox validation remain open.
