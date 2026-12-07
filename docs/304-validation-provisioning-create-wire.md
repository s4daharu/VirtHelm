# Exercise the existing bounded provisioning workflows without a server

A socket-free fixture drives the production controller and Dio gateway
under QEMU and LXC with synthetic 8.4 and 9.2 version labels. Both require
the exact origin, token, live destination and VMID recheck. The fixture
checks the exact destination permission path and the constrained payload:
a QEMU VM shell, or an unprivileged LXC container with validated template
and root filesystem storage. No optional or secret-bearing fields are
accepted by the fixture.

The LXC path reads the template list and validates both storage permission
paths. A disputed root filesystem pool, wrong template permission, wrong
destination permission or an unconfirmed VMID stops before submission.
A valid task retains the reservation through terminal status and the
subsequent inventory refresh. A lost reply or task ID for another VMID
keeps the reservation and is not replayed.

There was no live Proxmox access or production behavior change.
Backend, live ACL, physical Android and independent review remain open.
