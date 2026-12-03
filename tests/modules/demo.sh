# demo.sh: test-only module that changes nothing; it proves setup.sh loads config and dispatches.
MODULE_DESC="test-only module, changes nothing"

module_status() { printf 'demo status: public NIC is %s\n' "$PUBLIC_NIC"; }
module_apply() { printf 'demo apply\n'; }
module_remove() { printf 'demo remove\n'; }
