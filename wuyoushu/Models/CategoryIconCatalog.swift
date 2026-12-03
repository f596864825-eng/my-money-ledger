import SwiftUI
import UIKit

/// 一个可选的线条图标。
///
/// 底座用 iOS 自带的 SF Symbols：纯描边、随白天夜间自动换色、不用打包任何图片资源。
/// 名字只是候选，真正能不能用由 `CategoryIconCatalog.available` 在运行时用
/// `UIImage(systemName:)` 验一遍 —— 老系统上不存在的符号会被自动剔掉，
/// 渲染时还会退回 emoji，所以永远不会出现空白方块。
struct CategoryIcon: Identifiable, Hashable {
    let symbol: String
    let title: String
    let group: String

    var id: String { symbol }
}

enum CategoryIconCatalog {

    // MARK: - 图标库

    private static let raw: [(String, [(String, String)])] = [
        ("餐饮", [
            ("fork.knife", "餐饮"),
            ("cup.and.saucer", "咖啡"),
            ("takeoutbag.and.cup.and.straw", "外卖"),
            ("birthday.cake", "蛋糕"),
            ("carrot", "蔬菜"),
            ("fish", "海鲜"),
            ("leaf", "轻食"),
            ("flame", "烧烤"),
            ("sun.max", "早餐"),
            ("moon", "晚餐"),
            ("moon.stars", "夜宵"),
            ("person.3", "聚餐"),
            ("drop", "饮品"),
            ("takeoutbag.and.cup.and.straw.fill", "打包")
        ]),
        ("交通", [
            ("car", "打车"),
            ("bus", "公交"),
            ("tram", "地铁"),
            ("bicycle", "单车"),
            ("fuelpump", "加油"),
            ("parkingsign", "停车"),
            ("airplane", "飞机"),
            ("bolt.car", "充电"),
            ("car.2", "租车"),
            ("figure.walk", "步行"),
            ("ticket", "车票"),
            ("map", "导航"),
            ("clock.arrow.circlepath", "通勤")
        ]),
        ("购物", [
            ("cart", "购物"),
            ("bag", "购物袋"),
            ("creditcard", "刷卡"),
            ("giftcard", "礼品卡"),
            ("shippingbox", "快递"),
            ("tag", "标签"),
            ("cart.fill", "超市"),
            ("bag.fill", "网购"),
            ("banknote", "现金"),
            ("creditcard.fill", "银行卡"),
            ("shippingbox.fill", "包裹"),
            ("tag.fill", "折扣")
        ]),
        ("居住", [
            ("house", "居住"),
            ("building.2", "物业"),
            ("drop.fill", "水费"),
            ("bolt", "电费"),
            ("flame.fill", "燃气"),
            ("wifi", "网费"),
            ("wrench", "维修"),
            ("hammer", "装修"),
            ("bed.double", "家具"),
            ("bathtub", "浴室"),
            ("lightbulb", "灯具"),
            ("key", "门锁"),
            ("trash", "垃圾费"),
            ("house.fill", "房租")
        ]),
        ("娱乐", [
            ("gamecontroller", "游戏"),
            ("film", "电影"),
            ("music.note", "音乐"),
            ("headphones", "音响"),
            ("tv", "追剧"),
            ("ticket.fill", "演出"),
            ("theatermasks", "话剧"),
            ("sportscourt", "运动"),
            ("figure.run", "健身"),
            ("star", "会员"),
            ("camera", "摄影"),
            ("paintpalette", "爱好")
        ]),
        ("健康", [
            ("cross.case", "医疗"),
            ("pills", "药品"),
            ("heart", "健康"),
            ("heart.text.square", "体检"),
            ("bandage", "门诊"),
            ("cross", "医院"),
            ("bed.double.fill", "住院"),
            ("waveform.path.ecg", "心率")
        ]),
        ("教育", [
            ("book", "书籍"),
            ("books.vertical", "教材"),
            ("graduationcap", "学费"),
            ("pencil", "培训"),
            ("doc.text", "考试"),
            ("text.book.closed", "课程")
        ]),
        ("人情", [
            ("gift", "礼物"),
            ("envelope", "请柬"),
            ("person.2", "往来"),
            ("heart.fill", "随礼"),
            ("hand.thumbsup", "帮忙"),
            ("sparkles", "喜事")
        ]),
        ("收入", [
            ("dollarsign.circle", "工资"),
            ("briefcase", "兼职"),
            ("chart.bar", "提成"),
            ("chart.pie", "分红"),
            ("yensign.circle", "收入"),
            ("arrow.up.right.circle", "收益"),
            ("percent", "利息"),
            ("arrow.uturn.left", "退款"),
            ("star.circle", "奖学金"),
            ("building.columns", "银行"),
            ("arrow.left.arrow.right", "转账"),
            ("repeat", "周期性")
        ]),
        ("宠物", [
            ("pawprint", "宠物"),
            ("hare", "兔子"),
            ("ladybug", "小虫"),
            ("tortoise", "乌龟"),
            ("ant", "蚂蚁")
        ]),
        ("数码", [
            ("iphone", "手机"),
            ("laptopcomputer", "电脑"),
            ("desktopcomputer", "台式机"),
            ("applewatch", "手表"),
            ("headphones.circle", "耳机"),
            ("printer", "打印"),
            ("externaldrive", "存储"),
            ("cable.connector", "配件")
        ]),
        ("生活服务", [
            ("scissors", "理发"),
            ("person.crop.circle", "个人"),
            ("phone", "电话"),
            ("envelope.fill", "邮寄"),
            ("doc.plaintext", "账单"),
            ("shield", "保险"),
            ("umbrella", "雨具")
        ]),
        ("金融", [
            ("chart.line.uptrend.xyaxis", "上涨"),
            ("chart.line.downtrend.xyaxis", "下跌"),
            ("dollarsign.square", "外币"),
            ("bitcoinsign.circle", "加密")
        ]),
        ("工作", [
            ("building.2.fill", "公司"),
            ("person.3.fill", "团队"),
            ("doc.text.fill", "合同"),
            ("folder", "文件")
        ]),
        ("其他", [
            ("shippingbox", "其他"),
            ("ellipsis.circle", "杂项"),
            ("questionmark.circle", "未知"),
            ("exclamationmark.triangle", "罚款"),
            ("arrow.down.circle", "支出"),
            ("minus.circle", "扣款"),
            ("plus.circle", "充值"),
            ("arrow.triangle.2.circlepath", "循环"),
            ("clock", "时间")
        ])
    ]


    /// 第二批补充：把每个分组再铺厚一点。重名的由 available 去重，先出现的优先。
    private static let rawExtra: [(String, [(String, String)])] = [
        ("餐饮", [
            ("carrot.fill", "蔬菜"),
            ("leaf.fill", "轻食"),
            ("cup.and.saucer.fill", "茶饮"),
            ("fork.knife.circle", "正餐"),
            ("drop.fill", "饮料")
        ]),
        ("交通", [
            ("car.fill", "自驾"),
            ("bus.fill", "公交卡"),
            ("tram.fill", "地铁卡"),
            ("airplane.circle", "机票"),
            ("parkingsign.circle", "停车费"),
            ("bicycle.circle", "骑行"),
            ("ferry", "轮渡"),
            ("car.circle", "网约车")
        ]),
        ("购物", [
            ("cart.badge.plus", "囤货"),
            ("bag.badge.plus", "加购"),
            ("giftcard.fill", "储值卡"),
            ("creditcard.circle", "卡片"),
            ("wallet.pass", "钱包"),
            ("tag.circle", "价签")
        ]),
        ("居住", [
            ("house.circle", "家"),
            ("building", "公寓"),
            ("drop.triangle", "水费单"),
            ("bolt.fill", "电费单"),
            ("flame", "燃气灶"),
            ("wifi.exclamationmark", "断网"),
            ("lightbulb.fill", "照明"),
            ("key.fill", "钥匙"),
            ("trash.fill", "垃圾")
        ]),
        ("娱乐", [
            ("gamecontroller.fill", "游戏机"),
            ("film.fill", "影院"),
            ("music.note.list", "歌单"),
            ("headphones.circle.fill", "耳机"),
            ("tv.fill", "电视"),
            ("theatermasks.fill", "戏剧"),
            ("sportscourt.fill", "球场"),
            ("figure.run.circle", "跑步"),
            ("paintpalette.fill", "绘画"),
            ("trophy", "比赛")
        ]),
        ("健康", [
            ("cross.case.fill", "急救"),
            ("pills.fill", "处方药"),
            ("bandage.fill", "包扎"),
            ("heart.circle", "心脏"),
            ("staroflife", "急诊")
        ]),
        ("教育", [
            ("book.fill", "课本"),
            ("graduationcap.fill", "毕业"),
            ("pencil.circle", "练习"),
            ("doc.text.magnifyingglass", "复习")
        ]),
        ("人情", [
            ("gift.fill", "送礼"),
            ("envelope.open", "收帖"),
            ("person.2.fill", "聚会"),
            ("rosette", "礼金")
        ]),
        ("收入", [
            ("dollarsign.circle.fill", "薪水"),
            ("yensign.circle.fill", "到账"),
            ("sterlingsign.circle", "外币"),
            ("chart.bar.fill", "业绩"),
            ("chart.pie.fill", "分红"),
            ("arrow.up.right.circle.fill", "增值")
        ]),
        ("宠物", [
            ("pawprint.fill", "爪印"),
            ("hare.fill", "兔子"),
            ("tortoise.fill", "乌龟"),
            ("ladybug.fill", "小虫"),
            ("ant.fill", "蚂蚁"),
            ("teddybear", "玩偶")
        ]),
        ("数码", [
            ("iphone.homebutton", "手机"),
            ("ipad", "平板"),
            ("speaker.2", "音箱"),
            ("hifispeaker", "音响")
        ]),
        ("生活服务", [
            ("person.crop.circle.fill", "头像"),
            ("phone.fill", "通话"),
            ("envelope.badge", "邮件"),
            ("archivebox", "收纳"),
            ("umbrella.fill", "雨伞"),
            ("snowflake", "冷气")
        ]),
        ("工作", [
            ("briefcase.fill", "公文包"),
            ("building.columns.fill", "机构"),
            ("folder.fill", "资料"),
            ("archivebox.fill", "归档")
        ]),
        ("其他", [
            ("ellipsis.circle.fill", "更多"),
            ("questionmark.circle.fill", "未知"),
            ("exclamationmark.triangle.fill", "警告"),
            ("minus.circle.fill", "扣款"),
            ("plus.circle.fill", "充值"),
            ("arrow.clockwise.circle", "周期"),
            ("clock.fill", "时间")
        ])
    ]

    private static var combined: [(String, [(String, String)])] {
        raw + rawExtra
    }

    /// 当前系统真的能画出来的图标，首次访问时算一遍。
    /// 去重按 symbol 走，同名的只保留第一次出现的位置。
    static let available: [CategoryIcon] = {
        var seen = Set<String>()
        var result: [CategoryIcon] = []
        for (group, items) in combined {
            for (symbol, title) in items where !seen.contains(symbol) {
                guard UIImage(systemName: symbol) != nil else { continue }
                seen.insert(symbol)
                result.append(CategoryIcon(symbol: symbol, title: title, group: group))
            }
        }
        return result
    }()

    static let groups: [String] = {
        var ordered: [String] = []
        for icon in available where !ordered.contains(icon.group) {
            ordered.append(icon.group)
        }
        return ordered
    }()

    private static let index: [String: CategoryIcon] = {
        var map = [String: CategoryIcon]()
        for icon in available { map[icon.symbol] = icon }
        return map
    }()

    static func icons(in group: String) -> [CategoryIcon] {
        available.filter { $0.group == group }
    }

    static func icon(for symbol: String) -> CategoryIcon? {
        index[symbol]
    }

    static func exists(_ symbol: String) -> Bool {
        index[symbol] != nil
    }

    /// 搜索：按图标名或分组名匹配，空格分隔的多关键词取交集。
    static func search(_ keyword: String) -> [CategoryIcon] {
        let trimmed = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return available }
        let terms = trimmed.split(separator: " ").map(String.init)
        return available.filter { icon in
            terms.allSatisfy { term in
                icon.title.contains(term) || icon.group.contains(term) || icon.symbol.contains(term.lowercased())
            }
        }
    }

    // MARK: - 内置分类的默认图标

    /// 分类 key（含二级）→ 默认符号。找不到就用 emoji 兜底。
    private static let defaults: [String: String] = [
        // 一级支出
        "dining": "fork.knife",
        "transport": "car",
        "shopping": "cart",
        "entertainment": "gamecontroller",
        "housing": "house",
        "medical": "cross.case",
        "education": "book",
        "social": "gift",
        "transfer": "arrow.left.arrow.right",
        "other": "shippingbox",
        "homelife": "house",
        // 一级收入
        "salary": "dollarsign.circle",
        "parttime": "briefcase",
        "investment": "chart.pie",
        "redpacket_income": "gift",
        "refund": "arrow.uturn.left",
        "other_income": "sparkles",
        // 餐饮二级
        "breakfast": "sun.max",
        "lunch": "fork.knife",
        "dinner": "moon",
        "midnight": "moon.stars",
        "takeout": "takeoutbag.and.cup.and.straw",
        "snack": "birthday.cake",
        "fruit": "carrot",
        "drink": "drop",
        "coffee": "cup.and.saucer",
        "grocery": "cart",
        "gathering": "person.3",
        "tobacco": "flame",
        // 交通二级
        "bus": "bus",
        "metro": "tram",
        "taxi": "car",
        "bicycle": "bicycle",
        "gas": "fuelpump",
        "parking": "parkingsign",
        "toll": "road.lanes",
        "wash": "drop.triangle",
        "maintain": "wrench.and.screwdriver",
        "train": "tram.fill",
        "flight": "airplane",
        "ship": "ferry",
        // 购物二级
        "clothes": "tshirt",
        "shoes": "tag",
        "bag": "bag",
        "cosmetics": "sparkles",
        "jewelry": "diamond",
        "digital": "iphone",
        "appliance": "powerplug",
        "furniture": "house",
        "daily": "cart.fill",
        "baby": "figure.and.child.holdinghands",
        "shop_books": "book.closed",
        "home": "house.fill",
        // 娱乐二级
        "movie": "film",
        "game": "gamecontroller",
        "ktv": "music.mic",
        "music": "music.note",
        "sport": "sportscourt",
        "travel": "airplane",
        "show": "theatermasks",
        "bar": "cup.and.saucer.fill",
        "membership": "tv",
        "toy": "teddybear",
        // 居住二级
        "rent": "house",
        "mortgage": "building.columns",
        "property": "building.2",
        "utility": "drop",
        "gasbill": "flame",
        "heating": "thermometer",
        "internet": "wifi",
        "repair": "wrench",
        // 医疗二级
        "clinic": "cross.case",
        "medicine": "pills",
        "hospital": "bed.double",
        "checkup": "heart.text.square",
        "dental": "mouth",
        "eye": "eye",
        "health": "leaf",
        // 教育二级
        "tuition": "graduationcap",
        "course": "text.book.closed",
        "training": "pencil",
        "books": "books.vertical",
        "stationery": "pencil.circle",
        "exam": "doc.text",
        "online": "laptopcomputer",
        // 人情二级
        "redpacket": "gift",
        "gift": "gift.fill",
        "treat": "fork.knife",
        "wedding": "heart.fill",
        "elders": "person.2",
        "charity": "heart.circle",
        // 转账二级
        "wechat": "arrow.left.arrow.right",
        "alipay": "yensign.circle",
        "bank": "building.columns",
        "cash": "banknote",
        "repay": "creditcard",
        "fee": "doc.plaintext",
        // 其他二级
        "misc": "ellipsis.circle",
        "lost": "questionmark.circle",
        "fine": "exclamationmark.triangle",
        "accident": "bandage",
        // 居家生活二级
        "housekeeping": "sparkles",
        "cleaning": "drop.fill",
        "express": "shippingbox",
        "phonebill": "phone",
        "pet": "pawprint",
        "consumable": "cart",
        "flower": "leaf.fill"
    ]

    static func defaultSymbol(for key: String) -> String? {
        guard let symbol = defaults[key], exists(symbol) else { return nil }
        return symbol
    }
}
