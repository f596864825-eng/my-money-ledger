# 金库 · 本地记账 App（源代码）

一款纯本地运行的 iOS 原生记账应用，最低支持 iOS 15.0。所有账目只保存在手机本地，不需要注册账号，也不会上传云端。

- 应用名：金库
- Bundle ID：`com.mymoney.ledger`
- 当前版本：1.5.0（Build 31）
- 技术栈：Swift 5.9 / SwiftUI / CoreData / Vision / WidgetKit / App Intents

## 功能概览

| 模块 | 说明 |
|------|------|
| 财务总览 | 净资产（资产 − 欠款）、可用现金、本月收支与结余，一屏可见 |
| 账户与负债 | 现金、微信、支付宝、储蓄卡、信用卡、花呗、借呗；逐张卡记录余额 / 欠款，记账后自动扣减 |
| 信用卡还款 | 选择还款账户与金额，欠款和储蓄卡余额同时冲减，保留还款记录 |
| 快捷记账 | 四则运算金额输入、分类与二级分类、时间感知的二级预选、常用付款方式 |
| 截图识别 | 本地 Vision OCR 识别微信 / 支付宝 / 银行账单截图，识别后先出确认卡片，可改分类和金额 |
| 余额快照 | 识别微信零钱、支付宝余额、储蓄卡余额及信用卡账单页；识别结果可就地校正，并保留可撤销的校准记录 |
| 优惠记录 | 识别「原价 / 优惠 / 实付」三行结构，账本按实付入账；「本月已省」页按月汇总逐笔优惠 |
| 预算与统计 | 按月 / 按分类预算，收支趋势、分类占比、付款方式统计 |
| 体检 | 本地规则检查账单异常（重复记账、缺分类、账户方向等），不依赖网络 |
| 导入导出 | CSV 导入 / 导出、文本粘贴导入、完整数据备份与恢复 |
| 系统扩展 | 快捷指令（截图自动记账）、语音记账、桌面小组件、分享扩展 |

## 目录结构

```
.
├── project.yml                    # XcodeGen 工程定义（版本号、依赖、target）
├── Info.plist                     # 主应用 Info.plist
├── AssetLife.xcodeproj            # 由 project.yml 生成的 Xcode 工程
├── wuyoushu/                      # 主应用源码
│   ├── wuyoushuApp.swift          # App 入口、截图检测与识别调度
│   ├── Models/                    # CoreData 实体与本地模型（账户、优惠、余额校准等）
│   ├── Services/                  # 解析、OCR、账本计算、规则、存储等业务服务
│   ├── ViewModels/
│   ├── Views/
│   │   ├── Home/                  # 首页总览、账户编辑、优惠页、体检页、历史明细
│   │   ├── Bookkeeping/           # 记账、账单列表、账单详情、预算、导入导出、统计
│   │   └── Components/            # 通用组件（确认卡片、分类图标、选择器、提示条等）
│   ├── Extensions/                # Swift / SwiftUI 扩展
│   ├── Utilities/                 # 路由、常量、工具
│   ├── Resources/                 # 旧版数据模型、提示音
│   ├── AssetLife.xcdatamodeld/    # CoreData 模型（已冻结）
│   └── *.lproj/                   # 中英文本地化
├── wuyoushuTests/                 # 单元测试（19 个测试文件）
├── BookkeepingWidget/             # 桌面小组件
├── BookkeepingIntentsExtension/   # App Intents / 快捷指令
├── ShareExtension/                # 分享扩展
├── ShortcutTemplates/             # 快捷指令模板
├── scripts/                       # 开发与校验脚本
├── docs/                          # 设计、迁移与解析基线文档
└── backend/                       # 早期版本的后端规则服务（当前 App 运行不依赖）
```

`SPEC.md`、`IOS15_COMPAT_PLAN.md`、`docs/` 与 `backend/` 是早期迭代保留的技术文档与代码，供参考；当前 App 的运行和构建不需要后端。

## 构建

环境要求：macOS、Xcode 16 或更高版本、[XcodeGen](https://github.com/yonaskolb/XcodeGen)。

```bash
brew install xcodegen
xcodegen generate
open AssetLife.xcodeproj
```

选择 `AssetLife` scheme 运行即可。命令行构建：

```bash
xcodebuild archive \
  -project AssetLife.xcodeproj \
  -scheme AssetLife \
  -configuration Release \
  -archivePath build/AssetLife.xcarchive \
  -sdk iphoneos \
  CODE_SIGNING_ALLOWED=NO \
  CODE_SIGNING_REQUIRED=NO \
  CODE_SIGN_IDENTITY="" \
  PROVISIONING_PROFILE_SPECIFIER="" \
  SKIP_INSTALL=NO
```

把 `build/AssetLife.xcarchive/Products/Applications/AssetLife.app` 放进 `Payload/` 后压缩为 `.ipa` 即得到未签名安装包，可用全能签 / Sideloadly 等工具签名安装。

仓库内的 `.github/workflows/build-ipa.yml` 提供了手动触发的云端出包流程（`workflow_dispatch`），会同时通过 Artifacts 与 Release 资产产出未签名 IPA。

## 测试

`wuyoushuTests/` 覆盖解析器、账本计算、分类、偏好、余额快照、优惠解析、诊断等模块。CI 中运行的测试子集见 `.github/workflows/build-ipa.yml` 的 `only-testing` 列表：

```bash
xcodebuild test \
  -project AssetLife.xcodeproj \
  -scheme AssetLife \
  -destination 'platform=iOS Simulator,name=iPhone 15' \
  -only-testing:AssetLifeTests/PaymentMethodTests \
  -only-testing:AssetLifeTests/DiscountParserTests \
  -only-testing:AssetLifeTests/BalanceSnapshotParserTests \
  CODE_SIGNING_ALLOWED=NO
```

`scripts/discount_sim.py` 是优惠解析规则的 Python 版本，可以在没有 Xcode 的机器上直接跑版式回归：

```bash
python scripts/discount_sim.py
```

## 数据与隐私

- 账目数据存储在应用沙盒的 CoreData 数据库中，不联网上传。
- 优惠记录、余额校准记录以 JSON 形式保存在本机 `UserDefaults`，与 CoreData 交易按 id 关联，不影响原数据库结构。
- 截图识别使用系统 Vision 框架在设备端完成，图片不会离开手机。
- 备份文件由用户主动导出到「文件」App，是否分享由用户决定。

## 版本记录（近期）

- **1.5.0 (31)**：优惠（原价 / 优惠 / 实付）识别与手动录入、「本月已省」按月汇总页、账单列表与详情展示原价和优惠、截图链路透传优惠并纠正金额
- **1.4.2 (30)**：修复微信 / 支付宝余额截图识别失效；新增借呗负债；识别结果可就地编辑
- **1.4.1 (29)**：截图识别微信零钱 / 支付宝余额 / 储蓄卡余额 / 信用卡账单，新增可撤销的余额校准
- **1.4.0 (27)**：账户逐卡余额与自动扣减、信用卡还款、首页净资产总览

## 许可

MIT License，见 `LICENSE`。
