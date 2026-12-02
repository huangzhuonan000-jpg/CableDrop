# USB 传输测速 / Transfer benchmarks

## iPhone 16 Pro · USB

iPhone 16 Pro 经 USB-C 扩展坞连接，协商链路速率为 10 Gb/s（USB 3）。应用层单路传输**约 210 MB/s，2 GB 约 10 秒**。每组测 5 轮，每轮共发送 2,000,000,000 字节。所有轮次均收到手机的 SHA-256 校验回执，掉线 0 次。发送前计算散列、转封装及传输后导入照片的耗时另计。

An iPhone 16 Pro connected through a USB-C hub negotiated a 10 Gb/s USB 3 link. CableDrop delivered **about 210 MB/s on one stream, or about 10 seconds for 2 GB**. Each configuration ran five times with a total of 2,000,000,000 bytes per run. The phone confirmed SHA-256 verification on every run, with zero disconnects. Source hashing, remuxing and Photos import take additional time.

## 首次单路测速 / Initial single-stream test

| 最小吞吐 / Min MB/s | 中位吞吐 / Median MB/s | 最大吞吐 / Max MB/s | 2 GB 中位用时 / Median s |
| ---: | ---: | ---: | ---: |
| 217.81 | 220.17 | 221.69 | 9.08 |

## 1、2、4 路对照 / Stream comparison

另一天用同一部 iPhone 和相同的 USB 接法对照测速。每轮的 2 GB 总量均分到各路。表中吞吐量是各路合计的速度，增幅以当天的单路中位数为基准。

The comparison ran on a different day using the same iPhone and USB setup. Each run split the same 2 GB evenly across the streams. Throughput is the aggregate rate across all streams. Gains use the single-stream median from that day as the baseline.

| 并发连接 / Streams | 中位吞吐 / Median MB/s | 2 GB 中位用时 / Median s | 吞吐增幅 / Gain |
| ---: | ---: | ---: | ---: |
| 1 | 207.79 | 9.625 | — |
| 2 | 229.27 | 8.723 | +10.34% |
| 4 | 236.28 | 8.465 | +13.71% |

对照测试中，单路首轮冷启动测得 44.28 MB/s，其余四轮为 207.67 至 211.50 MB/s。表中中位数包含全部五轮。双路和四路的吞吐增幅均低于 20%，因此日常文件发送默认使用单路。

The first single-stream run in the comparison recorded a cold-start low of 44.28 MB/s. The other four ranged from 207.67 to 211.50 MB/s. The median includes all five runs. Both parallel configurations improved throughput by less than 20%, so regular file transfers default to one stream.

## 在自己的 USB 连接上复测 / Repeat over USB

在 iPhone 前台打开直传，插线并解锁，双击 `scripts/benchmark.command`。它为 1、2、4 路各跑五轮。也可以从源码根目录运行下面的命令。多部手机时对每个 `bench` 命令加 `--device <id>`。

Open CableDrop on the unlocked, wired iPhone. Double-click `scripts/benchmark.command` to run five rounds each at 1, 2 and 4 streams. Alternatively, run these commands from the source folder. With multiple phones, append `--device <id>` to each benchmark.

```sh
scripts/build-cli.sh
mac/.build/release/cabledrop devices
for streams in 1 2 4; do
  mac/.build/release/cabledrop bench --size 2GB --runs 5 --streams "$streams"
done
```

并行对照从所有连接就绪后开始计时，到最后一路收到校验回执时结束。样本在 Mac 临时目录生成，手机在内存中校验后丢弃。普通文件传输还会在手机上暂存、复核和导入照片。MB/s 使用十进制单位。

The stream comparison starts timing once all connections are ready and stops at the last verified receipt. Samples are generated in Mac temporary storage and discarded after in-memory verification on the phone. A regular file also requires staging, a full verification pass and Photos import. MB/s uses decimal units.
