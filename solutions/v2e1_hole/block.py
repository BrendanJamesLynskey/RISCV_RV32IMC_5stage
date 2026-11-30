def block(r):
    # 0x7fffffff = 0x7fffffff * 1; the multiply must write it to a register other than x0
    return ["li x5, 0x7fffffff", "li x6, 1", "mul x7, x5, x6"]
