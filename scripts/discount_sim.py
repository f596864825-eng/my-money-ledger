# -*- coding: utf-8 -*-
"""DiscountParser 的 Python 复刻：Swift 在本地编译不了，先用同逻辑跑真实版式。"""
import re

ORIGINAL_KEYWORDS = ["原价", "原金額", "原金额", "商品金额", "订单金额", "消费金额"]
DISCOUNT_KEYWORDS = ["优惠", "立减", "满减", "减免", "折扣", "红包", "抵扣", "优惠券", "已省", "立省", "让利"]
PAID_KEYWORDS = ["实付", "付款金额", "支付金额", "实收", "合计", "总计", "应付", "交易金额"]
ID_KEYWORDS = ["单号", "订单号", "流水号", "商户号", "交易号", "序号", "卡号", "手机号", "编号", "凭证号"]

AMOUNT_PATTERN = r"[0-9]{1,3}(?:,[0-9]{3})*(?:\.[0-9]{1,2})?|[0-9]+(?:\.[0-9]{1,2})?"
AMOUNT_RE = re.compile(AMOUNT_PATTERN)
CURRENCY_RE = re.compile(r"¥\s*(" + AMOUNT_PATTERN + r")")

MAP = {"￥": "¥", "．": ".", "，": ",", "０": "0", "１": "1", "２": "2", "３": "3", "４": "4",
       "５": "5", "６": "6", "７": "7", "８": "8", "９": "9", "−": "-", "－": "-", "—": "-",
       "：": ":", "（": "(", "）": ")"}


def normalize(raw):
    return "".join(MAP.get(ch, ch) for ch in raw.strip())


def r2(v):
    return round(v + 1e-9, 2)


def amounts(line):
    out = []
    for m in AMOUNT_RE.finditer(line):
        token = m.group(0)
        prev = line[m.start() - 1] if m.start() > 0 else None
        nxt = line[m.end()] if m.end() < len(line) else None
        if prev and prev in ":：/":
            continue
        if nxt and nxt in ":%／/":
            continue
        if prev and prev in "年月日时分秒":
            continue
        if nxt and nxt in "年月日时分秒":
            continue
        if prev and prev in "(（":
            continue
        cleaned = token.replace(",", "")
        has_decimal = "." in cleaned
        integer_part = cleaned.split(".")[0]
        if not has_decimal and len(integer_part) >= 6:
            continue
        try:
            v = float(cleaned)
        except ValueError:
            continue
        if v > 0:
            out.append(v)
    return out


def amounts_after_currency(line):
    out = []
    for m in CURRENCY_RE.finditer(line):
        cleaned = m.group(1).replace(",", "")
        try:
            v = float(cleaned)
        except ValueError:
            continue
        if v > 0:
            out.append(v)
    return out


def contains_any(line, keywords):
    return any(k in line for k in keywords)


def is_id_line(line):
    return any(k in line for k in ID_KEYWORDS)


def amount_near(line, lines, index):
    c = amounts_after_currency(line)
    if c:
        return c[0]
    a = amounts(line)
    if a:
        return a[0]
    lookahead = min(index + 3, len(lines) - 1)
    if lookahead <= index:
        return None
    for nxt in range(index + 1, lookahead + 1):
        cand = lines[nxt]
        if is_id_line(cand):
            continue
        if (contains_any(cand, ORIGINAL_KEYWORDS) or contains_any(cand, DISCOUNT_KEYWORDS)
                or contains_any(cand, PAID_KEYWORDS)):
            return None
        c2 = amounts_after_currency(cand)
        if c2:
            return c2[0]
        a2 = amounts(cand)
        if a2:
            return a2[0]
    return None


def make_label(line):
    t = line.replace("¥", "")
    t = AMOUNT_RE.sub("", t)
    t = t.replace("已优惠", "")
    t = t.replace("优惠金额", "")
    t = t.replace("  ", " ")
    for k in ["优惠券", "优惠", "立减", "满减", "减免", "折扣", "红包", "抵扣", "已省", "立省"]:
        if t.startswith(k):
            t = t[len(k):]
            break
    t = t.strip(" ·-—:：,¥")
    if not t or t == "优惠":
        return None
    noise = set("折省已优惠减红包券 ·:：-—")
    if len(t) < 2 or all(ch in noise for ch in t):
        return None
    return t[:20]


def hero_amount(lines):
    for line in lines[:6]:
        t = line.strip()
        has_minus = t.startswith("-")
        if not has_minus:
            continue
        body = t[1:].replace("¥", "").replace(" ", "")
        if "." not in body:
            continue
        try:
            v = float(body)
        except ValueError:
            continue
        if v > 0:
            return v
    return None


def is_sane(o, d, p):
    return d > 0.004 and o >= d - 0.004 and p >= -0.004 and abs(o - d - p) <= 0.02


def parse(lines, paid_hint=None):
    norm = [normalize(x) for x in lines]
    norm = [x for x in norm if x]
    original = discount = paid = label = None
    for i, line in enumerate(norm):
        if is_id_line(line):
            continue
        if original is None and contains_any(line, ORIGINAL_KEYWORDS):
            original = amount_near(line, norm, i)
        if discount is None and contains_any(line, DISCOUNT_KEYWORDS):
            ratio_only = ("折" in line and "¥" not in line)
            if not ratio_only:
                v = amount_near(line, norm, i)
                if v and v > 0:
                    discount = v
                    label = make_label(line)
        if paid is None and contains_any(line, PAID_KEYWORDS):
            paid = amount_near(line, norm, i)
    if paid is None:
        paid = hero_amount(norm)
    if paid is None:
        paid = paid_hint

    if original is not None and discount is not None:
        dp = r2(original - discount)
        rp = paid if (paid is not None and abs(paid - dp) <= 0.02) else dp
        return (r2(original), r2(discount), r2(rp), label, 0.95) if is_sane(original, discount, rp) else None
    if original is not None and paid is not None:
        dd = r2(original - paid)
        if dd <= 0.004:
            return None
        return (r2(original), r2(dd), r2(paid), label, 0.8) if is_sane(original, dd, paid) else None
    if discount is not None and paid is not None:
        do = r2(paid + discount)
        return (r2(do), r2(discount), r2(paid), label, 0.75) if is_sane(do, discount, paid) else None
    return None


# ---------------- 真实版式断言 ----------------
CASES = []

# 1 用户这张微信支付详情页（OCR 常见：标签和金额拆成两行）
CASES.append(("微信-用户截图-拆行", [
    "10:14",
    "林记九鲤千里香馄饨",
    "-14.70",
    "原价",
    "¥15.00",
    "优惠",
    "摇优惠·银行卡多笔立减已优惠¥0.30",
    "当前状态 支付成功",
    "收单机构 财付通支付科技有限公司",
    "支付时间 2026年12月6日 09:02:21",
    "支付方式 招商银行信用卡(4824)",
    "交易单号 4500000619202612061359901260",
    "经营单号 10117355332317965189340143639500",
], (15.00, 0.30, 14.70)))

# 2 微信同一页，OCR 把「原价 ¥15.00」合成一行
CASES.append(("微信-合并行", [
    "林记九鲤千里香馄饨",
    "-14.70",
    "原价 ¥15.00",
    "优惠 摇优惠·银行卡多笔立减已优惠¥0.30",
    "支付方式 招商银行信用卡(4824)",
], (15.00, 0.30, 14.70)))

# 3 支付宝三段式
CASES.append(("支付宝-三段", [
    "付款详情",
    "-23.80",
    "原价 ¥25.00",
    "优惠 -1.20",
    "实付 ¥23.80",
    "支付方式 花呗",
], (25.00, 1.20, 23.80)))

# 4 支付宝只给原价和合计
CASES.append(("支付宝-只有原价", [
    "麦当劳(万象城店)",
    "-23.80",
    "原价 ¥25.00",
    "合计 ¥23.80",
], (25.00, 1.20, 23.80)))

# 5 银行账单写法
CASES.append(("银行-消费/优惠/实付", [
    "交易详情",
    "消费金额 ¥128.00",
    "优惠金额 ¥8.00",
    "实付金额 ¥120.00",
    "交易时间 2026-12-06 12:31",
    "卡号 6225********4824",
], (128.00, 8.00, 120.00)))

# 6 只有优惠行 + 顶部大数字
CASES.append(("只有优惠行", [
    "瑞幸咖啡",
    "-9.90",
    "优惠 已优惠¥0.10",
], (10.00, 0.10, 9.90)))

# 7 完全没优惠
CASES.append(("无优惠", [
    "便利店",
    "-5.00",
    "当前状态 支付成功",
    "支付方式 零钱",
], None))

# 8 比例折扣不该被当成金额
CASES.append(("8.8折-不该认成8.8元", [
    "某咖啡店",
    "-18.00",
    "原价 ¥20.00",
    "折扣 8.8折",
], (20.00, 2.00, 18.00)))

# 9 0 元购：优惠等于原价
CASES.append(("0元购", [
    "某小店",
    "-0.00",
    "原价 ¥0.10",
    "优惠 ¥0.10",
], (0.10, 0.10, 0.00)))

# 10 单号里的数字不能被当金额
CASES.append(("单号干扰", [
    "交易单号 4200001856202612030",
    "-14.70",
    "原价 ¥15.00",
    "优惠 已优惠¥0.30",
], (15.00, 0.30, 14.70)))

# 11 全角数字
CASES.append(("全角", [
    "－１４．７０",
    "原价 ￥１５．００",
    "优惠 已优惠￥０．３０",
], (15.00, 0.30, 14.70)))

# 12 优惠金额折到下一行
CASES.append(("优惠折行", [
    "-14.70",
    "原价 ¥15.00",
    "优惠",
    "¥0.30",
    "支付方式 零钱",
], (15.00, 0.30, 14.70)))

# 13 千分位
CASES.append(("千分位", [
    "-1234.56",
    "原价 ¥1,300.00",
    "优惠 ¥65.44",
], (1300.00, 65.44, 1234.56)))

# 14 日期时间不误读
CASES.append(("日期时间", [
    "-15.00",
    "交易时间 2026年12月6日 09:02:21",
], None))

# 15 退款页：退款金额不是优惠
CASES.append(("退款页", [
    "退款详情",
    "+14.70",
    "退款金额 ¥14.70",
    "原订单金额 ¥15.00",
], None))

# 16 只有优惠 + 没有原价也没有实付 → 认不出，交回上层
CASES.append(("只有优惠", [
    "优惠 已优惠¥0.30",
], None))

# 17 优惠比原价还大：脏数据要挡住
CASES.append(("优惠超过原价", [
    "-1.00",
    "原价 ¥1.00",
    "优惠 ¥5.00",
], None))

# 18 「8折 已省¥5」这种带钱的要认
CASES.append(("折扣带金额", [
    "-15.00",
    "原价 ¥20.00",
    "8折 已省¥5.00",
], (20.00, 5.00, 15.00)))

failed = 0
for name, lines, expected in CASES:
    got = parse(lines)
    if expected is None:
        ok = got is None
    else:
        ok = got is not None and abs(got[0] - expected[0]) < 0.005 and abs(got[1] - expected[1]) < 0.005 \
             and abs(got[2] - expected[2]) < 0.005
    if not ok:
        failed += 1
        print("[FAIL] %-24s 期望=%s 实际=%s" % (name, expected, got))
    else:
        print("[ ok ] %-24s %s" % (name, got if got else "None"))

print("\n%d/%d 通过" % (len(CASES) - failed, len(CASES)))

# 额外：label 文案
print("\nlabel 抽样:")
print("  ", make_label("优惠 摇优惠·银行卡多笔立减已优惠¥0.30"))
print("  ", make_label("优惠金额 ¥8.00"))
print("  ", make_label("优惠 -1.20"))
