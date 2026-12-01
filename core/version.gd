class_name AppVersion
extends RefCounted

## 显示用的版本号（窗口标题、关于信息）。
## 自动更新需要能比大小的东西，但显示版本一直是 0.1beta：Release tag 写成
## v0.1-beta.<BUILD>，比较时只看尾部的构建号，老 tag 没有尾巴就是 0。

const NAME := "0.1beta"
const BUILD := 34


static func next_tag() -> String:
	return "v0.1-beta.%d" % BUILD
