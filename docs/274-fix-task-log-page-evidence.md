# Validate task log page evidence
VirtHelm 0.1.231 shows only uniquely numbered lines within the requested
100-line page. It rejects fractional, string and out-of-range identifiers,
and omits all rows sharing an eligible line number, including when one
duplicate has malformed text. A response larger than the requested limit
is unavailable rather than silently cut down to a plausible page.

An incomplete page with no usable lines is not an empty log. The task status
remains independent of the log; no new calls, downloads, persistence, or
permissions were added. Lines remain subject to the existing per-line text
limit and total 500-line inspection cap.

Contract: Proxmox's [task API](https://github.com/proxmox/pve-manager/blob/master/PVE/API2/Tasks.pm)
declares integer line numbers, and [the log reader](https://github.com/proxmox/pve-common/blob/master/src/PVE/Tools.pm)
increments the 1-based line counter against the requested zero-based offset.
Synthetic gateway fixtures cover duplicate, malformed, out-of-page and
oversized payloads. Widget coverage verifies the distinction between empty
and unusable pages. This is not live 8.4/9.2 ACL or device acceptance.
