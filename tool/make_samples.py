"""Generate sample novels for manual testing on device.

Two shapes that cover the awkward real-world cases:
  * plain GBK file, no table of contents
  * GBK file that starts with a 目录 block (headings with no body of their own)
"""
import os

out_dir = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..", "samples")
os.makedirs(out_dir, exist_ok=True)

TITLES = [
    "第一章 山雨欲来",
    "第二章 故人重逢",
    "第三章 夜行灯火",
    "第四章 剑试锋芒",
    "第五章 旧事重提",
    "第六章 春水东流",
    "第七章 孤城落日",
    "第八章 风起青萍",
    "第九章 雪落无声",
    "第十章 长夜将明",
    "第十一章 归途",
    "第十二章 尾声",
]

PARAGRAPHS = [
    "　　天还没有亮，林间的雾气顺着石阶往上爬，把远处的山门糊成了一团灰白。",
    "　　他把手里的灯往前举了举，火苗抖了一下，在风里拉出一道细长的影子。",
    "　　山道两旁的松树都有几百年了，枝干扭曲着伸向天空，像是要把什么抓住。",
    "　　“再走半个时辰就到了。”走在前面的人头也不回地说，声音被雾吞掉了一半。",
    "　　他应了一声，脚步却没有加快。不是走不动，是不想那么快走到。",
    "　　这十年里他无数次想过回来，每一次都在半路上停住，然后原路折返。",
    "　　风忽然大了，灯灭了。四下一片黑，只有脚底下的石阶还是硬的、凉的。",
    "　　记忆里的那条河还在，只是水浅了许多，露出大片灰白的卵石。",
    "　　他蹲下去洗了把脸，水冷得像刀，一下子把人从回忆里割出来。",
    "　　远处有鸡叫，接着是狗吠，然后整座村子像被谁轻轻推醒，慢慢亮起灯来。",
    "　　“你还是回来了。”老人在门口站着，手里端着一碗热汤，语气平淡得像是昨天才见过。",
    "　　他接过碗，热气扑在脸上，眼睛忽然有点酸，只好低头喝了一口。",
    "　　汤是咸的，放了很多盐，和十年前一个味道，一点没变。",
    "　　屋里的陈设也几乎没动，只是墙上多了一张泛黄的纸，写着几个字。",
    "　　他没有问那张纸是谁写的，老人也没有解释，两个人就这样坐着，听外面的风声。",
]


def chapter_body(index: int) -> str:
    count = 8 + (index * 3) % 7
    return "\n".join(PARAGRAPHS[(index + i) % len(PARAGRAPHS)] for i in range(count)) + "\n"


def build(with_toc: bool) -> str:
    parts = ["《雾中山》墨上客\n", "\n", "作者：墨上客\n", "类别：武侠 / 长篇\n", "\n"]
    if with_toc:
        parts.append("目录\n")
        for title in TITLES:
            parts.append(title + "\n")
        parts.append("\n")
    for index, title in enumerate(TITLES):
        parts.append(title + "\n")
        parts.append(chapter_body(index))
        parts.append("\n")
    return "".join(parts)


for name, with_toc in (("示例小说-雾中山-无目录.txt", False), ("示例小说-雾中山-带目录.txt", True)):
    text = build(with_toc)
    path = os.path.join(out_dir, name)
    with open(path, "w", encoding="gbk", newline="\n") as handle:
        handle.write(text)
    print(f"{name}: {os.path.getsize(path)} bytes, {text.count(chr(10))} lines")

# A UTF-8 variant to check the other branch of the detector.
utf8_path = os.path.join(out_dir, "示例小说-雾中山-UTF8.txt")
with open(utf8_path, "w", encoding="utf-8", newline="\n") as handle:
    handle.write(build(False))
print(f"示例小说-雾中山-UTF8.txt: {os.path.getsize(utf8_path)} bytes")
