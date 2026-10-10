"""Checks for false positives in the assembly residency witness."""

import unittest

from p2_codegen import register_chains


class RegisterChainTests(unittest.TestCase):
    def test_register_copy_preserves_arithmetic_identity(self):
        self.assertTrue(register_chains("add eax, 11\nmov r10d, eax\nimul r10d, 3"))

    def test_spill_everything_is_rejected(self):
        self.assertFalse(register_chains(
            "add eax, 11\nmov DWORD PTR [rbp-8], eax\n"
            "mov eax, DWORD PTR [rbp-8]\nimul eax, 3"))

    def test_spilling_an_alias_invalidates_all_copies(self):
        self.assertFalse(register_chains(
            "add eax, 11\nmov r10d, eax\nmov DWORD PTR [rbp-8], r10d\nimul eax, 3"))

    def test_immediate_scratch_registers_are_not_allocation(self):
        self.assertFalse(register_chains("mov eax, 22\nimul eax, 3"))

    def test_frame_address_arithmetic_is_not_allocation(self):
        self.assertFalse(register_chains("lea rax, [rbp-16]\nadd rax, 8"))

    def test_calls_and_branches_break_witnesses(self):
        for boundary in ("call helper", "jmp .Lnext\n.Lnext:"):
            with self.subTest(boundary=boundary):
                self.assertFalse(register_chains(f"add eax, 11\n{boundary}\nimul eax, 3"))


if __name__ == "__main__":
    unittest.main()
