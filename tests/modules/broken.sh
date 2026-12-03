# broken.sh: test-only module whose status fails on an unchecked command, to test failure reporting.
MODULE_DESC="test-only module, status always fails"

module_status() {
    false
    printf 'should not get here\n'
}
