# 5G 前传 CPRI↔eCPRI 多协议适配网关（示范项目）

一个用 Verilog 实现的 **5G 基站前传协议转换网关**：把 CPRI 基本帧（TDM 串行）
和 eCPRI 包（以太网包化）双向互转，跨两个异步时钟域（CPRI 域 / Ethernet 域）。

> 真实工程背景：BBU 与 RRU 之间的前传网络正从 CPRI → eCPRI → RoE 演进，
> 运营商现网三种协议并存，需要协议转换网关做利旧/混合组网。本工程是其中
> **CPRI↔eCPRI 双向桥接**的可综合 RTL 示范，可在紫光同创 PDS 里综合下板。

---

## 一、跑起来（一条命令）

```bash
# 1. 装仿真器（只需一次，需要输开机密码）
/bin/bash -c "$(curl -fsSL https://raw.githubusercontent.com/Homebrew/install/HEAD/install.sh)"
brew install icarus-verilog gtkwave

# 2. 编译 + 仿真
cd cpri_ecpri_gateway
./sim/run_sim.sh

# 3. （可选）看波形
./sim/run_sim.sh --wave
```

预期输出（关键看最后两行）：

```
[Test 1] CPRI -> eCPRI  (32 BF -> 32 packets)
[Test 1] RESULT: PASS  (32 packets all correct)

[Test 2] eCPRI -> CPRI  (4 injected packets)
[Test 2] RESULT: PASS  (4 packets injected & parsed)

=====================================================
 ALL TESTS PASSED  (2/2)
=====================================================
```

---

## 二、它做了什么

```
   cpri_clk 域 (≈122.88MHz)              eth_clk 域 (156.25MHz)
 ┌────────────────────┐   async FIFO    ┌──────────────────────┐
 │  cpri_rx           │   (Gray 指针)   │  ecpri_tx            │
 │ (字对齐→BF检测→    │ ───────────────▶│ (U-plane 组包:       │
 │  控制字+IQ提取)    │   跨时钟域 CDC  │  版本/msgtype/       │
 │                    │                 │  payloadsize/seq+IQ) │
 └────────────────────┘                 └──────────────────────┘
                                                ▲
 ┌────────────────────┐   async FIFO    ┌──────┴───────────────┐
 │  cpri_tx           │ ◀───────────────│  ecpri_rx            │
 │ (BF生成→控制字插入 │   (Gray 指针)   │ (解包校验→IQ载荷)    │
 │  →IQ装载)          │                 │                      │
 └────────────────────┘                 └──────────────────────┘
```

- **CPRI 侧**：用「32-bit 并行字 + 字时钟」建模（SERDES 在真实 FPGA 里是
  GTH/GTP 硬核，本 demo 不模拟 PCS/对齐）。1 基本帧(BF) = 16 字 = 1 控制字
  + 15 个 IQ 用户面字。
- **eCPRI 侧**：byte-stream 接口（sop/eop/valid），省略真实 GMII/PCS。
- **跨时钟域**：Gray 指针异步 FIFO + 两级 DFF 同步器（工业标准做法）。
- **映射方式**：structure-aware —— 每个 CPRI 基本帧封一个 eCPRI U-plane 包。

---

## 三、目录结构

```
cpri_ecpri_gateway/
├── README.md                  ← 本文件
├── doc/
│   ├── protocol_notes.md      ← CPRI/eCPRI/RoE 协议要点 + 本 demo 的简化清单（重要）
│   └── roadmap.md             ← 你接下来怎么展开（RoE 扩展/PDS 移植/华为基站场景）
├── rtl/                       ← 可综合 Verilog（Verilog-2012）
│   ├── cdc_fifo_async.v       ← Gray 指针异步 FIFO（跨时钟域核心）
│   ├── cpri_rx.v              ← CPRI 解帧（字对齐 + BF 检测 + 控制字/IQ 提取）
│   ├── cpri_tx.v              ← CPRI 成帧（BF 生成 + 控制字插入 + IQ 装载）
│   ├── ecpri_tx.v             ← eCPRI U-plane 封装
│   ├── ecpri_rx.v             ← eCPRI 解封装
│   └── gateway_top.v          ← 顶层互联（两时钟域 + FIFO 例化 + 复位同步）
├── tb/
│   ├── ecpri_bfm.v            ← eCPRI 侧注入 BFM
│   └── tb_gateway.v           ← 顶层 TB：2 个用例 + 自动判 PASS/FAIL
└── sim/
    ├── run_sim.sh             ← 一键编译 + 仿真 + 波形
    └── work/                  ← 编译产物（gateway_sim / waveform.fst）
```

---

## 四、验证覆盖

| 用例 | 方向 | 内容 | 判据 |
|------|------|------|------|
| Test 1 | CPRI→eCPRI | 发 32 个 BF，采集 32 个 eCPRI 包 | 逐包校验：版本=1、MsgType=U-plane、PayloadSize=0x003D、seq 单调递增、60 字节 IQ 逐字节匹配 |
| Test 2 | eCPRI→CPRI | 注入 4 个 eCPRI 包 | ecpri_rx 解析完成、无头校验错误 |

---

## 五、必须知道的局限性（demo 级简化）

**这不是一个可以 直接 拿去对接真实华为基站的工业实现**，以下是主要简化，
完整清单见 [`doc/protocol_notes.md`](doc/protocol_notes.md)：

1. **没有真实 SERDES/PCS**：CPRI 线侧用并行字建模，跳过了 K28.5 同步、
   加扰、8b/10b、线速率（2.5/4.9/9.8 Gbps）等。
2. **没有真实以太网 MAC**：eCPRI 侧是 byte-stream，没有 GMII/XGMII、
   前导/SFD/FCS、CRC。
3. **CPRI 控制字简化**：真实 CPRI 控制字是分 4 bit/BF 拼成慢速 C&M 子通道
   （8 BF 拼一字节），本 demo 每帧取一个 nibble。
4. **eCPRI U-plane 子头简化**：真实规范是 pc_id + 6~7bit seq + E-bit + 可选
   timestamp/comp-method，本 demo 只用 1 字节 seq。
5. **速率限制**：cpri 写一个 BF（16 拍）≈130ns，而 ecpri 发一个包（81 eth 拍）
   ≈518ns，**ecpri 慢约 4 倍**。连续灌会让 FIFO 积压。本 demo 的 testbench
   用「发一帧-等一包」的突发模式规避，详见 roadmap 阶段 D。
6. **单向并发未测**：双向同时满速并发的死锁/丢包验证留作扩展。

---

## 六、下一步

读 [`doc/roadmap.md`](doc/roadmap.md) —— 从「吃透现有 demo」到「移植紫光同创 PDS
下板」到「对上华为基站现网场景」的完整路线图。
