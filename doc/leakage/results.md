| Result | Build | N (fixed / random) | cycles | HD model max abs t | HW model max abs t | HD+HW model max abs t |
|---|---|---|---|---|---|---|
| Message decode, unmasked | unmasked | 3992 (2011 / 1981) | 93 | 82.7 (FAIL) | 60.4 (FAIL) | 77.4 (FAIL) |
| Message decode, masked, before the fix (no share separation) | masked | 2992 (1480 / 1512) | 2999 | 18.8 (FAIL) | 3.3 (pass) | 16.4 (FAIL) |
| Message decode, masked, shares separated | masked | 1962 (946 / 1016) | 3799 | 3.9 (pass) | 3.9 (pass) | 3.9 (pass) |
| Message decode, broken mask | broken | 3992 (2011 / 1981) | 163 | 25.7 (FAIL) | 29.5 (FAIL) | 28.0 (FAIL) |
| Decode, unmasked, bit-matched classes | unmasked | 3992 (2011 / 1981) | 93 | 85.4 (FAIL) | 60.5 (FAIL) | 82.7 (FAIL) |
| Decode, masked, shares separated, bit-matched classes | masked | 2946 (1449 / 1497) | 3799 | 3.5 (pass) | 3.5 (pass) | 3.7 (pass) |
| Decode, broken mask, bit-matched classes | broken | 3992 (2011 / 1981) | 163 | 11.1 (FAIL) | 15.1 (FAIL) | 12.2 (FAIL) |
| Re-encryption compare, unmasked | unmasked | 976 (462 / 514) | 5500 | 97.5 (FAIL) | 112.9 (FAIL) | 170.2 (FAIL) |
| Re-encryption compare, masked, shares separated (c' arrives unshared) | masked | 492 (234 / 258) | 22848 | 27.4 (FAIL) | 28.9 (FAIL) | 29.3 (FAIL) |
| Compare of shares (c' arrives shared), before the fix | masked | 1932 (943 / 989) | 1803 | 199.3 (FAIL) | 3.4 (pass) | 119.7 (FAIL) |
| Compare of shares (c' arrives shared), shares separated | masked | 1962 (962 / 1000) | 3527 | 3.5 (pass) | 3.2 (pass) | 2.9 (pass) |
| Compare of shares, one constant write between shares (C-level experiment) | masked | 1960 (957 / 1003) | 2068 | 22.0 (FAIL) | 3.2 (pass) | 13.7 (FAIL) |
| Compare of shares, five constant writes between shares (C-level experiment) | masked | 1960 (957 / 1003) | 3866 | 3.3 (pass) | 3.2 (pass) | 3.3 (pass) |
| Null run: masked decode, shares separated, identical inputs, random labels | masked | 1962 (1008 / 954) | 3799 | 3.2 (pass) | 3.5 (pass) | 3.5 (pass) |
| Null run: masked compare of shares, shares separated, identical inputs, random labels | masked | 1962 (962 / 1000) | 3527 | 3.7 (pass) | 3.2 (pass) | 3.3 (pass) |
| Null run: five-write C-level compare, identical inputs, random labels | masked | 1960 (961 / 999) | 3866 | 4.0 (pass) | 3.7 (pass) | 3.7 (pass) |
| AES-128 first round, Zkne, unmasked | unmasked | 5992 (2998 / 2994) | 55 | 160.7 (FAIL) | 67.4 (FAIL) | 127.1 (FAIL) |
