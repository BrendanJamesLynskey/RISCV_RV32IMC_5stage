| Result | Build | N (fixed / random) | cycles | HD model max abs t | HW model max abs t | HD+HW model max abs t |
|---|---|---|---|---|---|---|
| Message decode, unmasked | unmasked | 3992 (2015 / 1977) | 93 | 75.3 (FAIL) | 57.6 (FAIL) | 72.4 (FAIL) |
| Message decode, masked | masked | 5992 (3019 / 2973) | 3065 | 26.6 (FAIL) | 8.3 (FAIL) | 23.4 (FAIL) |
| Message decode, broken mask | broken | 3992 (2015 / 1977) | 115 | 32.8 (FAIL) | 30.4 (FAIL) | 31.6 (FAIL) |
| Decode, unmasked, bit-matched classes | unmasked | 3992 (2015 / 1977) | 93 | 83.3 (FAIL) | 58.9 (FAIL) | 82.4 (FAIL) |
| Decode, masked, bit-matched classes | masked | 5992 (3019 / 2973) | 3065 | 23.8 (FAIL) | 8.2 (FAIL) | 17.2 (FAIL) |
| Decode, broken mask, bit-matched classes | broken | 3992 (2015 / 1977) | 115 | 33.8 (FAIL) | 17.4 (FAIL) | 34.9 (FAIL) |
| Re-encryption compare, unmasked | unmasked | 978 (508 / 470) | 5398 | 100.0 (FAIL) | 111.9 (FAIL) | 168.6 (FAIL) |
| Re-encryption compare, masked (c' arrives unshared) | masked | 484 (248 / 236) | 19164 | 102.0 (FAIL) | 27.7 (FAIL) | 63.6 (FAIL) |
| Compare of shares (c' arrives shared) | masked | 1932 (985 / 947) | 1806 | 196.6 (FAIL) | 13.8 (FAIL) | 117.2 (FAIL) |
| Compare of shares, shares kept apart by one constant write (experiment) | masked | 1932 (985 / 947) | 2068 | 22.5 (FAIL) | 10.5 (FAIL) | 13.4 (FAIL) |
| Compare of shares, five constant writes between shares (experiment) | masked | 1932 (985 / 947) | 3814 | 4.9 (pass) | 12.5 (FAIL) | 12.5 (FAIL) |
| Null run: masked decode, identical inputs, random labels | masked | 2992 (1459 / 1533) | 3065 | 4.7 (pass) | 4.7 (pass) | 4.5 (pass) |
| AES-128 first round, Zkne, unmasked | unmasked | 5992 (3019 / 2973) | 55 | 160.0 (FAIL) | 70.4 (FAIL) | 127.4 (FAIL) |
