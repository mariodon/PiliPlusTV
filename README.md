<div align="center">
    <img width="200" height="200" src="assets/images/logo/logo.png">
</div>



<div align="center">
    <h1>PiliPlusTV</h1>
<div align="center">

中文 | [English](README.en.md)

![GitHub repo size](https://img.shields.io/github/repo-size/mariodon/PiliPlusTV)
![GitHub Repo stars](https://img.shields.io/github/stars/mariodon/PiliPlusTV)
![GitHub all releases](https://img.shields.io/github/downloads/mariodon/PiliPlusTV/total)
</div>
    <p>使用Flutter开发的BiliBili第三方客户端</p>
    
<img src="assets/screenshots/510shots_so.png" width="32%" alt="home" />
<img src="assets/screenshots/174shots_so.png" width="32%" alt="home" />
<img src="assets/screenshots/850shots_so.png" width="32%" alt="home" />
<br/>
<img src="assets/screenshots/main_screen.png" width="96%" alt="home" />
<br/>
</div>


<br/>

## TV 遥控适配

基于 [PiliPlus](https://github.com/bggRGjQaUbCoE/PiliPlus) 维护的 TV 适配分支，保留原有手机端及 DLNA 等功能。

- 电视设备自动启用 TV 模式；未识别的设备可在设置中手动开启「TV 模式」，重启生效。首页从侧栏进入设置；方向键只选择视频卡片，不停在三点按钮上，选中视频时按 Menu 打开该视频的三点菜单。
- TV 模式支持实验性的局域网投屏接收（SSDP / Blink 发现、NVA 控制及 UPnP 入口）。应用在前台且连接 Wi-Fi 或以太网时，可接收手机投片和播放控制；可在「投屏设置」中关闭「允许手机投屏」，或通过「投屏接收状态」查看设备名称、UUID 和地址。「重置投屏设备标识」会断开投屏会话并更换 UUID，不影响账号、其它设置或投屏开关。
- 投屏播放支持视频弹幕，暂停、跳转和倍速会同步弹幕；可通过手机遥控界面或电视播放界面的弹幕开关控制显示。
- 点播和直播默认全屏。Menu 键显示/隐藏播放控制栏，上下键可唤出控制栏，无操作 5 秒后自动隐藏。
- 控制栏隐藏时，确认键播放/暂停；点播长按确认键临时加速，松开恢复原速。左右短按预览 10 秒，长按 400ms 后每 100ms 推进 30 秒，松手后跳转；底部仅显示目标时间 / 总时长与进度，不遮挡画面。
- 控制栏内用方向键移动焦点、确认键执行；顶部操作按钮也用白框标记焦点。「详情」打开视频信息或直播聊天。返回键先关闭弹窗或控制栏，再退出视频。
- 画质和倍速菜单用白框标记遥控焦点、勾标记当前设置；方向键浏览，确认后应用，返回不改设置。
- 视频详情使用宽屏面板，简介、评论、UP 主和选集在面板内切换；方向键浏览内容，返回键回到播放器。评论的发表和排序入口固定在顶部，不遮挡阅读；评论正文和子回复只用细侧线标记焦点，不整块染色。评论详情中上下阅读，按确认进入可见图片或按钮，再次确认打开或操作。
- TV 动态页不显示发布入口；选中动态时按 Menu 打开该条动态的更多操作，返回后继续浏览。
- 动态详情的正文用侧边线标记阅读栏；上下分段阅读，左右切换栏并保留位置。按确认进入可见控件，再选择作者主页、更多或插图。
- 图片可遥控全屏打开；确认键切换缩放，放大后方向键平移，原始比例下左右切图，长图可上下阅读；返回后保留原阅读位置。
- 动态的评论回复在独立窗口中打开，返回键关闭窗口并回到原评论。
- 登录、账号切换、搜索和设置弹窗支持遥控操作；设置选项仅在确认后应用。
- 无痕模式的「保存为永久」和「仅本次」支持左右键选择、确认键应用；TV 选择窗口不自动消失，返回键采用「仅本次」。
- 「我的」页上下键切换相邻区域，左右键在同一行选择；从侧栏返回会恢复原入口，收藏等预览卡片支持方向键和确认键。

Android 包名仍为 `com.example.piliplus`，不能与原版并装；覆盖安装需要相同签名。

## 适配平台

- [x] Android
- [x] iOS
- [x] Pad
- [x] Windows
- [x] Linux

[![Packaging status](https://repology.org/badge/vertical-allrepos/piliplus.svg)](https://repology.org/project/piliplus/versions)

## refactor

- [ ] gRPC [wip]
- [x] 用户界面
- [x] 其他

## feat

- [x] 编辑动态
- [x] DLNA 投屏
- [x] 离线缓存/播放
- [x] 移动端支持点击弹幕悬停，点赞、复制、举报 by [@My-Responsitories](https://github.com/My-Responsitories)
- [x] 播放音频
- [x] 跳过番剧片头/片尾
- [x] 安卓端 `loudnorm` 适配 by [@My-Responsitories](https://github.com/My-Responsitories)
- [x] Win/Mac 支持极验、短信登录 by [@My-Responsitories](https://github.com/My-Responsitories)
- [x] 视频截取动图 by [@My-Responsitories](https://github.com/My-Responsitories)
- [x] AI 原声翻译
- [x] SuperChat
- [x] 播放课堂视频
- [x] 发起投票
- [x] 发布动态/评论支持`富文本编辑`/`表情显示`/`@用户`
- [x] 修改消息设置
- [x] 修改聊天设置
- [x] 展示折叠消息
- [x] 查看用户图文
- [x] 动态话题
- [x] 直播分区
- [x] 分享`视频`/`番剧`/`动态`/`专栏`/`直播`至消息
- [x] 创建/修改/删除关注分组
- [x] 移除粉丝
- [x] 直播弹幕发送表情
- [x] 收藏夹排序
- [x] 稍后再看 ~~`未看`~~ / `未看完` / ~~`已看完`~~ 分类
- [x] WebDAV 备份/恢复设置
- [x] 保存评论/动态
- [x] 高级弹幕 by [@My-Responsitories](https://github.com/My-Responsitories)
- [x] 取消/置顶评论
- [x] 记笔记
- [x] 多账号支持 by [@My-Responsitories](https://github.com/My-Responsitories)
- [x] 屏蔽带货动态/评论
- [x] 互动视频
- [x] 发评/动态反诈
- [x] 高能进度条
- [x] 滑动跳转预览视频缩略图
- [x] Live Photo
- [x] 复制/移动/排序收藏夹/稍后再看视频
- [x] 超分辨率
- [x] 合并弹幕
- [x] 会员彩色弹幕
- [x] 播放全部/继续播放/倒序播放
- [x] Cookie登录
- [x] 显示视频分段信息
- [x] 调节字幕大小
- [x] 调节全屏弹幕大小
- [x] 收藏夹/稍后再看多选删除
- [x] 搜索用户动态
- [x] 直播弹幕
- [x] 修改头像/用户名/签名/性别/生日
- [x] 创建/编辑/删除收藏夹
- [x] 评论楼中楼查看对话
- [x] 评论楼中楼定位点击查看的评论
- [x] 评论楼中楼按热度/时间排序
- [x] 评论点踩
- [x] 私信发图
- [x] 投币动画
- [x] 取消/追番，更新追番状态
- [x] 取消/订阅合集
- [x] SponsorBlock
- [x] 显示视频完整合集
- [x] 三连动画
- [x] 番剧三连
- [x] 带图评论
- [x] 视频TAG
- [x] 筛选搜索
- [x] 转发动态
- [x] 合集图片
- [x] 删除/置顶/撤回私信
- [x] 举报用户/评论/视频/动态
- [x] 删除/发布/置顶文本/图片动态
- [x] 其他

## opt

- [x] 专栏界面
- [x] 私信界面
- [x] 收藏面板
- [x] PIP
- [x] 视频封面
- [x] 回复界面
- [x] 系统通知
- [x] 评论显示
- [x] 亮度调节
- [x] 视频播放
- [x] 视频staff
- [x] 防止bottomsheet遮挡全屏视频
- [x] 其他

## fix

- [x] 番剧分集点赞/投币/收藏
- [x] bugs

<br/>

## 功能

- [x] 推荐视频列表(app端)
- [x] 最热视频列表
- [x] 热门直播
- [x] 番剧列表
- [x] 屏蔽黑名单内用户视频
- [x] 无痕模式（播放视为未登录）
- [x] 游客模式（推荐视为未登录）

- [x] 用户相关
  - [x] 粉丝、关注用户、拉黑用户查看
  - [x] 用户主页查看
  - [x] 关注/取关用户
  - [x] 离线缓存
  - [x] 稍后再看
  - [x] 观看记录
  - [x] 我的收藏
  - [x] 站内私信
  
- [x] 动态相关
  - [x] 全部、投稿、番剧分类查看
  - [x] 动态评论查看
  - [x] 动态评论回复功能

- [x] 视频播放相关
  - [x] 双击快进/快退
  - [x] 双击播放/暂停
  - [x] 垂直方向调节亮度/音量
  - [x] 垂直方向上滑全屏、下滑退出全屏
  - [x] 水平方向手势快进/快退
  - [x] 全屏方向设置
  - [x] 倍速选择/长按2倍速
  - [x] 硬件加速（视机型而定）
  - [x] 画质选择（高清画质未解锁）
  - [x] 音质选择（视视频而定）
  - [x] 解码格式选择（视视频而定）
  - [x] 弹幕
  - [x] 字幕
  - [x] 记忆播放
  - [x] 视频比例：高度/宽度适应、填充、包含等
     
- [x] 搜索相关
  - [x] 热搜
  - [x] 搜索历史
  - [x] 默认搜索词
  - [x] 投稿、番剧、直播间、用户搜索
  - [x] 视频搜索排序、按时长筛选
    
- [x] 视频详情页相关
  - [x] 视频选集(分p)切换
  - [x] 点赞、投币、收藏/取消收藏
  - [x] 相关视频查看
  - [x] 评论用户身份标识
  - [x] 评论(排序)查看、二楼评论查看
  - [x] 主楼、二楼评论回复功能
  - [x] 评论点赞
  - [x] 评论笔记图片查看、保存

- [x] 设置相关
  - [x] 画质、音质、解码方式预设      
  - [x] 图片质量设定
  - [x] 主题模式：亮色/暗色/跟随系统
  - [x] 震动反馈(可选)
  - [x] 高帧率
  - [x] 自动全屏
  - [x] 横屏适配
- [ ] 等等

<br/>

## 下载

TV 版本请关注本仓库的 [Releases](https://github.com/mariodon/PiliPlusTV/releases)，也可克隆仓库在本地编译；[上游 Releases](https://github.com/bggRGjQaUbCoE/PiliPlus/releases) 不包含这里的 TV 适配。

<br/>

## 声明

此项目（PiliPlus）是个人为了兴趣而开发，仅用于学习和测试，请于下载后24小时内删除。
所用API皆从官方网站收集，不提供任何破解内容。
在此致敬原作者：[guozhigq/pilipala](https://github.com/guozhigq/pilipala)
在此致敬上游作者：[orz12/PiliPalaX](https://github.com/orz12/PiliPalaX)
本仓库做了更激进的修改，感谢原作者的开源精神。

感谢使用


<br/>

## 致谢

- [bilibili-API-collect](https://github.com/SocialSisterYi/bilibili-API-collect)
- [flutter_meedu_videoplayer](https://github.com/zezo357/flutter_meedu_videoplayer)
- [media-kit](https://github.com/media-kit/media-kit)
- [dio](https://pub.dev/packages/dio)
- 等等

<br/>
<br/>
<br/>

## Star History

<a href="https://star-history.dera.page/#mariodon/PiliPlusTV&Date">
 <picture>
   <source media="(prefers-color-scheme: dark)" srcset="https://star-history.dera.page/svg?repos=mariodon/PiliPlusTV&type=Date&theme=dark" />
   <source media="(prefers-color-scheme: light)" srcset="https://star-history.dera.page/svg?repos=mariodon/PiliPlusTV&type=Date" />
   <img alt="Star History Chart" src="https://star-history.dera.page/svg?repos=mariodon/PiliPlusTV&type=Date" />
 </picture>
</a>
