# 部署图片不显示：给本地 Cursor 的交接

整理时间：2026-12-12 03:15（北京时间）
状态：没有在游戏里验证过。不能说部署图已经修好。

## 现象

部署后的工事物体是存在的。悬停状态、剩余弹药小字、阔剑地雷的检测圈都会画出来，但地上的工事图本身不显示。用户截图里原版房屋、桌椅、僵尸和角色都正常。

用户还说过点击部署的位置不对。放置预览和部署后的物体用的是同一套 `mtd_fort_01_*` 精灵。如果预览图也不显示，落点会很难对准。2026-12-11 14:18 那次是另一件事：当时图还能看见，但画面位置和实际挡住人的格子有偏差。

## 当前磁盘

可玩模组：`C:\Users\ZhuanZ1\Zomboid\mods\MilitaryTowerDefense`

- 根目录和 `42/mod.info` 都是 `modversion=0.1.33`
- 显示名 `Firebase`，内部 id 仍是 `MilitaryTowerDefense`，文件夹没有改名
- `42/mod.info` 现在是：
  - `pack=MilitaryTowerDefense`
  - `pack=MilitaryTowerDefense2x_v33`
  - `tiledef=MilitaryTowerDefense 7421`
- 贴图目录：
  - `MilitaryTowerDefense.pack`，2026-12-12 03:12，111,740 字节，page `mtd_fort_010`，42 张，画布 64×128
  - `MilitaryTowerDefense2x_v33.pack`，2026-12-12 03:12，272,642 字节，当前被 mod.info 引用
  - `MilitaryTowerDefense2x.pack`，2026-12-12 00:01，308,104 字节，仍在目录里，但现在的 mod.info 不再引用它
- 瓦片定义 `42/media/MilitaryTowerDefense.tiles` 仍是 2026-12-11 23:40，5,670 字节，瓦片集 `mtd_fort_01`，8×6
- 改 0.1.32 之前的备份：`C:\Users\ZhuanZ1\Zomboid\mods\_MilitaryTowerDefense_backup_0.1.31`
  - 那份 `42/mod.info` 是 0.1.31，pack 顺序是 `MilitaryTowerDefense2x` 然后 `MilitaryTowerDefense`

## 这次已经改过、但没有进游戏确认的内容

0.1.32：

- 新增 `42/media/lua/client/MilitaryTowerDefense/MTD_WorldDraw.lua`
- 弹药小字、悬停状态、阔剑检测圈改为共用 `MTD.Client.findIsoOnSquare` 和 `MTD.Client.worldToScreen`
- `MTD_Emplacement.lua` 增加 sprite diag 日志
- 修正了状态面板绘制失败时误打 loaded 的日志
- 当时准备了一套把 page 名改成 `mtd_fort_01` 的暂存包，没有装进可玩目录。不要装它。暂存位置：`C:\Users\ZhuanZ1\Desktop\blender_test\agent\mtd_fix_tmp\rebuild_0132\`

0.1.33：

- 重打了 1 倍包，并新增 `MilitaryTowerDefense2x_v33.pack`，mod.info 改为引用这个新的 2 倍包
- page 名仍是 `mtd_fort_010`
- 部署日志增加贴图尺寸；放置预览增加 `getTexture` 日志
- 处理记录里写过“0–25 用 0.1.24 的画布”。核对精灵矩形后，这个说法不成立：0.1.33 的 2 倍包里，`mtd_fort_01_0` 到 `_25` 的裁剪和偏移，既不等于 0.1.24，也不等于 0.1.31。画布尺寸本身是 128×256。

## 时间线

- 2026-12-11 04:28 用户说新图不显示
- 05:07 曾把原因归到画布 256×512，并缩回 128×256 / 64×128
- 14:18 用户还能看见部署物，只是图和碰撞格错开
- 后来截图变成只有状态和弹药字，没有工事图
- 23:55 用户再次说部署图不显示
- 00:01 0.1.29 恢复正常画布尺寸
- 00:09 重启后，00:12 仍然不显示
- 00:23 0.1.30
- 00:59 加载 0.1.30，01:01 仍然不显示
- 02:13 用户截图：弹药字、阔剑悬停、橙色检测圈都在，工事图全无
- 02:32 用户要求修复，并询问是否应改成对象方式、渲染共用

## 已经排除或不足以解释的说法

- 部署失败：日志有部署成功，附加显示也锚在对应格子
- 贴图包里没有图：拆包后能看到工事图
- 当前画布仍是 256×512：0.1.29 之后已回到 64×128 / 128×256，用户重启后仍说不显示
- 改显示名：改名发生在首次不显示之后，文件夹、id、pack、tiledef、精灵名都没跟着改
- 双包同名：0.1.24 也是双包，14:18 还能看见
- page 名 `mtd_fort_010` 对不上瓦片集 `mtd_fort_01`：0.1.24 能看见时也是这个 page 名。另外，能正常显示的 Crossed 和 BuildingCraft 的 page 名是贴图包文件名加页号，例如 `CrossedDecor0`、`BuildingCraft0`。把 page 改成 `mtd_fort_01` 没有依据

## 仍待查

- 0.1.27 同时重做了贴图包和瓦片定义。0.1.24 的 2 倍包有 26 张，画布 128×256，瓦片集 8×4。0.1.27 的 2 倍包有 42 张，画布 256×512，瓦片集 8×6。后来画布缩回了，但图仍然不显示，所以错误画布解释不了现在的状态
- 运行时对象有没有真正绑上这张贴图，还没有进游戏看过
- 0.1.33 换了 2 倍包文件名，也还没有进游戏看过
- 放置坐标链路此前看到的是 `DoTileBuilding` 的 x,y,z 传到 `MTD_DeployAction`，再传到服务端 `deployFromPlayer`。没有测到一个固定的点击偏移

## 设计

工事本体由游戏按 `IsoThumpable` 和 pack 精灵绘制，不是每个物品各自用 Lua 画外观。弹药小字、悬停状态、检测圈是另外的 Lua 覆盖层，0.1.32 已把其中重复的查找和坐标换算收进 `MTD_WorldDraw.lua`。新增工事应继续使用同一套 Defs 精灵名。没有证据时，不要把引擎瓦片改成 Lua 逐帧画图。

## 约束

- 不要改 `C:\Users\ZhuanZ1\Zomboid\mods\default.txt` 和存档
- 不要动 `SimpleAdminMenu_cn`、`CorpseHandling`、`test_sim`
- 不要把可玩目录包进 `Contents/`
- 不要重命名文件夹
- 不要发布 Steam
- 游戏开着时已加载的 Lua 和贴图不会热更新，需要完全退出再进
- 没进游戏看到结果，不要说已经修好
