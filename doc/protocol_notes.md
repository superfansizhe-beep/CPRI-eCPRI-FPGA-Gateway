# 协议要点 & 本 demo 的简化清单

> 这份文档讲清楚三件事：(1) 真实 CPRI/eCPRI/RoE 协议的关键点；
> (2) 本 demo **忠实还原**了哪些；(3) 本 demo **简化**了哪些（以及为什么）。
> 做项目答辩或写简历时，把简化点讲清楚比藏着更显工程素养。

---

## 一、CPRI（Common Public Radio Interface）

### 真实协议要点
- **本质**：BBU(REC) 和 RRU(RE) 之间的**恒定速率、点对点、串行**链路。
- **线速率档位**：614.4 / 1228.8 / 2457.6 / 3072 / 4915.2 / 6144 / 9830.4 Mbps。
- **帧结构**（分层）：
  - **基本帧 (Basic Frame, BF)** = 16 个 word（word0 = 控制字，word1..15 = IQ 用户面）
  - 一个 BF 的周期 = T_BF = 1 / (线速率/10bit / 字宽)。对 2457.6Mbps：T_BF ≈ 819.2ns
  - **超帧 (Hyperframe, HF)** = 256 个 BF ≈ 66.67µs（注意：CPRI 规范里 1 HF = 256 BF，
    「超帧」与「超超帧」术语在不同资料里有混用，本 demo 取 HF = 256 BF）
  - 一个无线帧（radio frame, 10ms LTE / 1ms NR）= 若干 HF。
- **控制字 word0** 的位域：低 4 位是 4 个慢速 C&M（控制与管理）子通道的
  **1 bit/4bit**，拼成字节需要 8 个 BF（每 BF 取 1 bit，4 个子通道交替）。
  还有同步字（K28.5）、hyperframe 编号等。
- **IQ 用户面**：word1..15 容纳天线载波（AxC），一个 AxC = I(若干 bit) + Q(若干 bit)。
  15 个 word 能装多少 AxC 取决于采样位宽（常见 15bit I/Q → 30bit/AxC）。
- **物理层**：8b/10b 编码 + 加扰 + K28.5 对齐字做字/帧同步（line bit sync →
  HFN sync 状态机）。

### 本 demo 的处理
| 项 | 真实 | 本 demo | 说明 |
|----|------|---------|------|
| 线接口 | 串行 SERDES (GTH/GTP) | **32-bit 并行字 + 字时钟** | 不模拟 PCS/对齐/SERDES，真实由 PDS 的 GTP/GTH PCS-PMA IP 提供 |
| 线速率 | 2.5/4.9/9.8 Gbps | cpri_clk ≈ 122.88MHz | demo 取常用 122.88MHz 字时钟 |
| 基本帧 | 16 word | **16 word（忠实）** | word0 控制 + word1..15 IQ |
| 控制字 | 4 bit/4 子通道拼字节 + K28.5 + HF# | **word0[3:0] = 1 个 nibble/帧** | 简化为每帧取一个 nibble，省略慢速 C&M 拼接、K28.5 同步 |
| 超帧 | 256 BF | **256 BF（忠实）** | 产生 hf_num[7:0] |
| IQ | AxC(15bit I + 15bit Q) | **32-bit 字** | demo 用 32bit，真实 IQ 宽度由参数定 |
| 8b/10b/加扰/同步 | 有 | **无** | 跳过 |

---

## 二、eCPRI（enhanced CPRI）

### 真实协议要点（eCPRI v1.2 / IEEE 1904.3 体系）
- **本质**：把 CPRI 的 IQ/C&M 数据**包化**到以太网上跑，解耦无线帧结构与物理链路。
- **通用头**（4 字节）：
  ```
  Octet 1: R(1) | C(1) | R(2) | Version(4)     Version = 0x1
  Octet 2: R(4) | MsgType(4)                   0=reset,1=msg,2=RT ctrl,...,0=U-plane 是 0x2
  Octet 3-4: PayloadSize(16, big-endian)       指_payload_字节数（不含通用头）
  ```
- **消息类型 (MsgType)**：0=Reset, 1=Sync, 2=RT Control/Data, ..., **0=U-plane(用户面 IQ)** 是 `0x2`。
  （注：不同版本 MsgType 编号有出入，U-plane 一致是 0x2）
- **U-plane 子头**（紧跟通用头）：
  ```
  pc_id (扩展位 + 序列号域), seq_id, E-bit, 可选 timestamp, comp. method, ...
  ```
  真实子头较复杂，涉及点云(point cloud)、压缩、多天线复用。
- **载荷**：IQ 样本，按 AxC × 时间排列。
- **传输**：通常跑在以太网上（UDP 或裸以太网），10G/25G/100G。

### 本 demo 的处理
| 项 | 真实 | 本 demo | 说明 |
|----|------|---------|------|
| 通用头 | 4 字节 | **忠实还原** | Octet1=0x10(Ver=1), Octet2=0x02(MsgType=U-plane), Octet3-4=PayloadSize |
| PayloadSize | 16bit | **= 61 (0x003D)** | = 1(seq) + 60(15字×4B IQ) |
| U-plane 子头 | pc_id+seq+E-bit+可选 ts/comp | **1 字节 seq_id** | 严重简化，省略 pc_id/comp/timestamp |
| 载荷 | Axc×time IQ | **15 个 32bit IQ 字（60B）** | 一个 BF 封一个包（structure-aware） |
| 以太网层 | UDP/裸以太网 + MAC(前导/SFD/FCS) | **byte-stream (sop/eop/valid)** | 省略 MAC/PCS，真实由 PDS 的 ETH MAC IP 提供 |
| 映射 | structure-aware 或 structure-agnostic | **structure-aware（1 BF = 1 包）** | |

---

## 三、RoE（Radio over Ethernet, IEEE 1904.3）

> 本 demo **未实现** RoE，仅作知识铺垫，留作 roadmap 阶段 C 的扩展。

### 要点
- RoE 是 IEEE 1904.3 标准化「CPRI 数据 over 以太网」的规范，eCPRI 是行业联盟规范，
  两者目标相近、细节不同（RoE 更贴近直接封装 CPRI 帧）。
- **两种映射模式**：
  - **structure-aware**：解析 CPRI 帧结构，按无线帧/子帧封包，包头带 timestamp。
    优点：高效、可丢包重配；缺点：依赖无线帧结构。
  - **structure-agnostic**：把 CPRI 流当透明比特流，按恒定速率切成等长包。
    优点：不依赖无线结构、对 CPRI 透传；缺点：不能利用结构信息。
- 本 demo 的 eCPRI「1 BF = 1 包」本质是 structure-aware 的思路，加 timestamp 即
  接近 RoE structure-aware。

---

## 四、跨时钟域（CDC）—— 本 demo 的工程核心

真实前传里 CPRI 时钟（如 122.88MHz）和以太网时钟（如 156.25MHz）是**异步**的，
数据跨域必须用**异步 FIFO**：

- **Gray 指针**：读写指针转成 Gray 码再跨域，保证跨时钟域采样时任意时刻只有 1 bit
  在跳变，避免采到中间值。
- **两级同步器**：跨域的指针用两级 DFF 打两拍，消除亚稳态（MTBF 指数级改善）。
- **空/满判断**：
  - 空 = 读指针(Gray) == 同步过来的写指针(Gray)
  - 满 = 写指针(Gray) 与 同步过来的读指针，最高两位相反、其余相同
- **本 demo 实现要点**（移植到 PDS 务必保持）：
  - 满判断用**寄存后**的 `wr_ptr_gray`，**不能用 `_next`** —— 否则和
    `wr_ptr_bin_next(= wr_ptr_bin + !wr_full)` 形成组合反馈环，仿真会零时间死循环
    （这是本项目调试中真实踩过的坑，已修复）。
  - 同步器寄存器综合时要标 `(* async_reg = "true" *)` 并对跨域路径 `set_false_path`。

---

## 五、为什么做这些简化（不是偷懒，是分层）

FPGA 工程的本质是**分层复用 IP**：

| 层 | 真实实现 | PDS 里换什么 |
|----|---------|-------------|
| 串行/对齐 (CPRI PCS) | GTH/GTP 硬核 | PDS 的 **GTP/GTH PCS-PMA** 向导 IP |
| 以太网 MAC | 硬 MAC + PCS | PDS 的 **ETH MAC** 向导 IP（或自写简化 MAC） |
| 跨时钟域 FIFO | 自写或 IP | 可保留本 RTL，或换 PDS 的 **FIFO** 原语 |
| 时钟 | PLL | PDS 的 **PLL** 向导 IP |
| 协议转换（本 demo的核心） | **RTL 逻辑** | **本 demo 的 RTL 直接复用** |

所以本 demo 把**协议转换逻辑**做扎实（这部分最体现设计能力，也最难复用现成 IP），
把 SERDES/MAC/PLL 留给厂家 IP —— 这正是工业界的真实分工。移植时**核心 RTL 几乎不动**，
只替换周边 IP 和约束。
