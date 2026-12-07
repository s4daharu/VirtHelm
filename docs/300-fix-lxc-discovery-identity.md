# Keep container provisioning tied to unambiguous discovery

The existing unprivileged LXC workflow reads the destination node's
storage and the enabled, active template pools on that node. It now
uses the same pool identity checks as storage inventory. Duplicate or
explicitly wrong-node pools cannot be offered as root filesystem
targets or queried for templates. Rows with no explicit node remain
valid in a node-scoped response.

Template listings with duplicate volume identities, unexpected node or
content declarations, or mismatched pool prefixes are incomplete.
Disputed entries are not offered, including a valid row with a padded
alias elsewhere in the same listing. Independent entries remain usable
as discovery evidence, not as approval to create: the existing
controller requires a complete fresh result before permission checks
and submission. No creation options, writes, or permissions were added.

The synthetic gateway test exercises both input orders and verifies that
no template request is made for a disputed pool. The controller test
checks that incomplete evidence blocks permission lookup and submission,
then verifies the complete-evidence path can still submit once. Neither substitutes
for live Proxmox ACL, storage plugin or Android acceptance tests.
