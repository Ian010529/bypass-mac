# 路线 1：直接读配置文件（最简单，最可靠）

原版配置存在**程序所在文件夹**（使用须知.txt 明确说明）。

## 在 VM 里做

1. 打开 Bypass（用你平时的方式）
2. **设置一个定时抢票任务**（这是关键，不设置就没有定时字段）
3. 关掉 Bypass
4. 打开 Bypass.exe 所在的文件夹

## 找这些文件

```
跟 Bypass.exe 同级目录，找：
  *.json          ← 最可能，Newtonsoft.Json 序列化
  *.config        ← .NET 标准配置
  *.dat / *.bin   ← 可能是 EncryptedData 加密后的
  Settings/       ← 可能有子目录
```

**把所有非 exe 的文件截图或复制出来给我。**

特别是名字带这些的：
- `FormSettingsJson` 对应的文件
- `TaskListJson` 对应的文件
- `ConfigID` / `EncryptedData`
