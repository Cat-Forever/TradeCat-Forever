<img src="TradeCat.png" alt="抱着旅行背包的黑白奶牛猫" width="104" align="right" />

# TradeCat

《魔兽世界：无限》国服手柄交易插件。打开拍卖行或商人窗口，背包会标灰对方不收的物品。扫一次拍卖行，离开后也能在物品提示里比较商人单价和拍卖行单价。

**v0.1.4** · 客户端 `1.60.1` / Interface `16001` · [安装](#安装与更新) · [按键](#按键速查) · [English](#english-quick-start) · [Credits](#credits)

本项目基于 **[Controller Companion v2.1.0](https://www.curseforge.com/wow/addons/controllercompanion/files/10531630)**（作者 **fitzsimmons6**，MIT）修改，是独立维护的衍生版本，无需安装原插件。感谢原作者为手柄玩家做的工作！

## 安装与更新

1. 退出游戏，下载并解压 [main 分支 ZIP](https://github.com/Cat-Forever/TradeCat-Forever/archive/refs/heads/main.zip)。
2. 把解压后**直接包含 `TradeCat.toc` 的文件夹**从 `TradeCat-Forever-main` 改名为 `TradeCat`，放入 `_forever_/Interface/AddOns/`。最终路径应为 `_forever_/Interface/AddOns/TradeCat/TradeCat.toc`。
3. 在角色选择界面停用 **Controller Companion** 及其背包和拍卖行扩展，再启用 **TradeCat**。如果检测到原插件已加载，TradeCat 会暂停运行，以免重复接管手柄输入。
4. 启用游戏原生手柄界面。进入游戏后输入 `/tcat` 打开设置。

更新时替换 `AddOns/TradeCat` 文件夹即可，不要删除 `WTF` 下的存档。TradeCat 不依赖 Baganator 或 Auctionator。建议一次只启用一个背包界面、一个拍卖行扫描器。

## 拍卖行与商人

**背包标灰**看的是当前窗口。已绑定的装备可能不能上拍，却可以卖给商人；仍可退款的物品也会在商人处保持明亮。标灰不会把物品标为垃圾，更不会自动出售。关闭窗口后恢复原样。

**扫描价格**：在拍卖行用肩键切到「扫描价格」，按 **A / ×**，或输入 `/tcat scan`。请保持窗口和该页开启。扫描覆盖整个市场，不限于背包内的物品；右侧列表只显示背包里匹配到报价的可拍卖物品，并按整组估值排序。切走该页、搜索其他物品或中止扫描时保留上次完整结果。

**物品提示**只增加商人单价和拍卖行单价。有哪项就显示哪项，不需要先扫描才能看商人单价。拍卖行报价来自上次扫描，不代表实时成交价；`≈` 表示同类物品的参考价。扫描时间和背包估值在快照页查看。

**自动卖垃圾、修理、公会修理默认关闭。** 可在「背包与物品 → 商人」中开启。自动出售范围包括灰色物品和手动标记的垃圾；锁定物品及设置为排除的背包不参与自动出售。锁定不会阻止手动售卖。

## 按键速查

以下以 Xbox / PlayStation 键位为例。R3 指按下右摇杆。

**中文搜索**：中文版默认不显示手柄字母键盘。搜索框获得焦点后可使用中文输入法，或让外部语音工具把识别出的文字写入输入框。TradeCat 本身不录音。需要手柄字母键盘时，在 `/tcat` →「背包与物品」开启「搜索时显示手柄字母键盘」。

| 场景 | 操作 |
| --- | --- |
| 背包、银行搜索 | 按双方框键（View / 触摸板）进入当前窗口的搜索框，边输入边筛选。再按一次退出输入。 |
| 拍卖行、角色库存搜索 | 在拍卖行购买页选中「搜索」按 A / ×，或在角色库存按双方框键。输入后按 A / × 搜索，Y / △ 删除末字，B / ○ 取消。按方向键下可选最近搜索。 |
| 背包 | 短按 R3 打开物品菜单，长按整理。可切换整合、分类、按包或游戏原生布局。 |
| 拍卖行 | LB / RB 或 L1 / R1 切换页面，扳机在背包和窗口间移动。长按 R3 临时返回原生拍卖行。 |
| 上架 | 在背包选中物品按 X / □ 放入出售栏。**默认最大可售数量**，数量栏按 A / × 回到 1 件，方向键左右微调。核对后长按 X / □ 上架。 |
| 价格快照 | A / × 开始或取消扫描，方向键上下选物品，右摇杆滚动，短按 R3 切换物品提示。 |
| 邮箱 | 在收件人框按 Y / △ 选择收件人。在背包物品或附件上按 X / □ 添加或取回附件。**焦点在其他位置时该键可能直接发送邮件。** |
| 银行 | 在背包或银行选中物品，按 X / □ 存取。 |

## 常用命令

| 命令 | 用途 |
| --- | --- |
| `/tcat` | 打开设置，可分别控制拍卖行标灰、商人标灰及单价提示。 |
| `/tcat scan` · `/tcat scan stop` · `/tcat price` | 开始扫描、停止扫描、查看最近一次扫描时间和报价数量。 |
| `/tcat bags` · `/tcat items` | 调整背包布局、打开角色库存。 |
| `/tcat auction off` · `/tcat auction on` | 切换原生与手柄拍卖行窗口。 |
| `/tcat mail list` · `/tcat mail wheel` | 切换收件人列表或轮盘。 |
| `/tcat vendor run` | **立即出售垃圾并修理**，不受自动开关限制。 |
| `/tcat report` | 查看本次游戏会话中的错误。反馈前请遮住私人信息。 |

游戏在正常退出或重载时保存设置和价格库。可识别服务器及阵营时，按两者隔离价格；服务器信息缺失时，改为当前角色单独保存，不影响扫描范围。

## English quick start

TradeCat is a Simplified Chinese gamepad trading addon for **WoW: Forever** (Interface `16001`). Rename the extracted folder containing `TradeCat.toc` to `TradeCat` and put it in `_forever_/Interface/AddOns/`. Disable Controller Companion and its Bags and Auction extensions before enabling TradeCat. Use `/tcat` for settings.

Run `/tcat scan` at the auction house to save market-wide reference prices. Tooltips show vendor and auction unit prices, not stack totals. Listings default to the maximum available quantity; press **A / ×** on the quantity field to set it to one. Automatic junk selling and repairs are off by default.

## Credits

- **[Controller Companion](https://www.curseforge.com/wow/addons/controllercompanion)** — **fitzsimmons6**. TradeCat 直接改编了 [v2.1.0-forever（文件 10531630）](https://www.curseforge.com/wow/addons/controllercompanion/files/10531630) 的公共界面、手柄输入、背包、银行、拍卖行、收件人、邮件附件及商人代码。原版权声明 **Copyright (c) 2026 fitzsimmons6** 和完整 [MIT 许可](LICENSE) 随项目保留。TradeCat is an independent derivative, not an official Controller Companion release.
- **[Baganator](https://www.curseforge.com/wow/addons/baganator)** — plusmouse。背包根据当前交易场景标灰、商人退款例外的功能参考。
- **[Auctionator](https://www.curseforge.com/wow/addons/auctionator)** — plusmouse、Borjamacare。全市场扫描、本地价格记录和物品单价提示的功能参考。TradeCat 不包含 Baganator 或 Auctionator 的源码、素材或价格库。
- **[ChatCat](https://github.com/Cat-Forever/ChatCat-Forever)** — StudentWan。TradeCat 的奶牛猫图标由 ChatCat 的猫咪图标改绘，怀里换成了旅行背包。

TradeCat 将交易相关模块整合为一个插件，并新增中文界面、价格快照、背包估值、交易场景标灰及单价提示。开发者可用 `lua5.1 tests/run.lua` 运行离线模拟，或用 `python tools/package.py` 构建只含游戏运行文件、README 和许可的安装包。
