# 每日预算 App 图标

主图源文件是 `app/dime/Assets.xcassets/AppIcon.appiconset/ios-marketing.png`。其他 iOS 图标槽和设置预览由同一生成原图按尺寸导出，不单独设计。当前样式为蓝底、白色账本/日历和蓝色 ¥，外轮廓保持方形，由 iOS 添加系统图标遮罩。

参考 [钱迹官方 App Store 图标](https://apps.apple.com/cn/app/id1473785373) 的蓝白配色、单个大图形和留白，未使用其 S 形货币标记。Apple Lookup 取得的参考图仅保存在任务私有 work 目录，不作为 App 资源打包。

生成方式：内置 `image_gen`，不使用 CLI 或本机 API Key。2026-11-04 生成的原图为 1254×1254、无透明通道；使用系统 `sips` 机械导出 16 个既有 iOS 槽和设置预览 1x/2x/3x，1024 主图不预制圆角。上游备用图标保留，设置页新增“每日预算”以便返回主图标；返回主图标时向系统传 `nil`。

正式原图、1024 图和验收放在本机任务目录。修改后的安装、实际桌面显示和资源清理以该目录回执为准。

## 最终生成提示词

```text
Use case: logo-brand. Asset type: a finished iPhone home-screen app icon for a personal daily budgeting app named 每日预算. The attached image is ONLY a visual-style reference: borrow its confident blue-and-white simplicity, large central mark, generous clear space and excellent small-size readability. Create a DISTINCT original budget icon. Full-bleed square 1024x1024 canvas with an opaque vivid azure-blue background. One large crisp white rounded ledger/calendar silhouette centered in the square, with two very simple binding notches near the top, containing a large bold blue yuan currency mark ¥ as clean negative space. Make the ledger/calendar and currency feel like one harmonious bold logo, perfectly optically centered, balanced, polished, flat vector-like finish, friendly modern geometric forms. Minimal detail, substantial shapes, readable at 48 px, only blue and white. NO app name, NO extra lettering, NO dollar sign, NO copied Qianji S mark, NO mockup or phone, NO shadows, NO 3D, NO texture, NO outer frame, NO rounded outer icon corners, NO transparent area: iOS will mask the square itself.
```
