# 你接下来怎么展开（路线图）

这份文档是给**你**的——拿到这个能跑通的 demo 之后，按什么顺序把它做深、做真、
做到能讲清楚和紫光同创/华为基站的关系。分 6 个阶段，越往后越接近工程落地。

---

## 阶段 A：吃透现有 demo（1~2 天）

目标：理解每一行 RTL 为什么这么写，能改参数看到行为变化。

1. **读 + 画**：对着 `gateway_top.v` 把数据流图画一遍（CPRI 域 → FIFO → ETH 域），
   标出每个信号的时钟域。
2. **改参数实验**（每改一个，重跑 `run_sim.sh` 看 PASS/FAIL）：
   - `cdc_fifo_async.v` 的 `ADDR_W`：从 5 改成 3（深 8），观察 FIFO 满了会怎样。
   - `ecpri_tx.v` 的 `IQ_PER_BF`：从 15 改成 7，看包结构怎么变（记得同步改 PayloadSize）。
   - `tb_gateway.v` 的 `NUM_PKTS_C2E`：加大到 100，验证稳定性。
3. **加断言**：在 `cpri_rx` 里加 `word_cnt <= 15` 的越界检查；
   在 FIFO 里加「满时还写 / 空时还读」的 illegal-state 报错。
4. **看波形**：`run_sim.sh --wave`，在 GTKWave 里找「一个 BF 怎么变成一个包」的完整过程，
   重点看 `bf_done`（跨域前后）、`fifo_rd_en`、`tx_sop/eop` 的时序关系。

---

## 阶段 B：逼近真实协议（3~5 天）

目标：把 demo 简化掉的协议位域补回来，让它更像真 CPRI/eCPRI。

1. **CPRI 控制字慢速 C&M 子通道**：
   - 真实是 4 个子通道每 BF 取 1 bit，8 个 BF 拼成 4 个字节。
   - 在 `cpri_rx` 里加一个 8-BF 移位寄存器，拼出 4 路慢速 C&M 字节流。
2. **CPRI 同步字**：模拟 K28.5 对齐字，加一个 line-bit-sync / HFN-sync 状态机
   （demo 现在假设线侧已同步）。
3. **eCPRI U-plane 子头**：补 `pc_id`、真实 `seq_id`(6~7bit)、`E-bit`，
   可选加 `timestamp`（radio frame 计数）和 `comp-method`。
4. **加扰/8b10b**（可选）：如果要在 GTH 上真跑，需要 8b/10b 编解码，可用 PDS IP。

---

## 阶段 C：加 RoE（IEEE 1904.3）（5~7 天）

目标：让网关支持三种协议（CPRI / eCPRI / RoE），这才是"多协议适配"。

1. **复用** eCPRI 的 U-plane 封装基础，新增 RoE 模块。
2. **structure-aware RoE**：在 eCPRI 包基础上加 radio-frame timestamp，
   按 10ms（LTE）/1ms（NR）无线帧对齐封包。
3. **structure-agnostic RoE**：另写一条通路，把 CPRI 流按恒定速率切等长包，
   不解析帧结构（透传）。
4. **模式选择**：顶层加 `mode[1:0]`（00=CPRI↔eCPRI, 01=CPRI↔RoE-SA,
   10=CPRI↔RoE-SAG），用 mux 切换。

---

## 阶段 D：真实以太网 + 速率匹配（5~7 天）

目标：把 byte-stream 换成真实 MAC，并解决 demo 的速率失配。

> **demo 的速率限制**（务必理解，是答辩高频问题）：
> cpri 写一个 BF（16 拍 @122.88M ≈ 130ns）远快于 ecpri 发一个包
> （S_LOAD 15拍 + S_SEND 65拍 = 81拍 @156.25M ≈ 518ns），即 **ecpri 慢约 4 倍**。
> 连续灌会让 FIFO 积压溢出。demo 用「发一帧-等一包」突发模式规避。

1. **真实 MAC**：byte-stream → 加前导(7B) + SFD(1B) + 目的/源 MAC + 长度/类型 +
   FCS(CRC32)。先 1G (GMII)，再 10G (XGMII)。可用 PDS 的 ETH MAC IP。
2. **解决速率失配的工程手段**（任选其一深入）：
   - **出口加宽**：eCPRI 每拍发 4 字节（32bit）而非 1 字节，S_SEND 从 65 拍降到 17 拍。
   - **流控（背压）**：FIFO 快满时回压 cpri 侧暂停发送（PAUSE 帧或自定义 backpressure）。
   - **多通道**：多个 eCPRI 包并行封（对应多 AxC），提高吞吐。
3. **双向并发测试**：CPRI→eCPRI 和 eCPRI→CPRI 同时满速，验证不死锁、不丢字节。

---

## 阶段 E：移植紫光同创 PDS 综合下板（7~10 天）

目标：把 RTL 搬进 Pango Design Suite，约束、综合、下板。

### IP 替换清单
| demo 里的东西 | PDS 里换成 |
|--------------|-----------|
| cpri_clk / eth_clk 生成 | PDS **PLL** 向导 IP |
| CPRI 线侧 SERDES | PDS **GTP/GTH PCS-PMA** 向导 IP（设线速率 2.5/4.9/9.8G） |
| 以太网 MAC | PDS **ETH MAC** 向导 IP |
| 跨时钟域 FIFO | 可保留本 RTL，或换 PDS **FIFO** 原语 |
| **协议转换核心 RTL** | **本 demo 的 RTL 直接复用**（cpri_rx/tx、ecpri_rx/tx） |

### 关键约束（SDC）
```tcl
# 两个异步时钟域之间设 false path（CDC）
set_false_path -from [get_clocks cpri_clk] -to [get_clocks eth_clk]
set_false_path -from [get_clocks eth_clk]  -to [get_clocks cpri_clk]

# 同步器寄存器标 async_reg，放在同一 slice 靠近布线
# （在 RTL 里给两级同步 DFF 加 (* async_reg = "true" *) 属性）

# 各时钟域内部正常约束
create_clock -name cpri_clk -period 8.138 [get_ports cpri_clk]
create_clock -name eth_clk  -period 6.400 [get_ports eth_clk]
```

### 时序收敛要点
- CDC 路径必须 `set_false_path`，否则综合器会拼命优化不可优化路径。
- FIFO 的 mem 让综合器推断成 Block RAM（本 RTL 用 `reg [..] mem [..]`，PDS 会自动推断）。
- 高扇出信号（如复位）走全局时钟网络（BUFG 等效）。

---

## 阶段 F：对上华为基站现网场景（写进简历/答辩）

目标：把 demo 放进真实的 5G 前传工程语境，讲清楚"为什么需要它"。

### 现网拓扑
```
              前传 (Fronthaul)
  BBU(REC) ◄──────────────────► RRU(RE)
   │                               │
   │ eCPRI/CPRI/RoE                │
   │                               │
   └── 基带处理                    └── 射频(功放/滤波/天线)
```

### 为什么要协议网关（运营商的真实痛点）
1. **利旧**：早期 4G RRU 是 CPRI 接口，5G BBU 升级到 eCPRI，中间需要网关转换。
2. **混合组网**：一个基站下既有 CPRI RRU 又有 eCPRI RRU，网关做协议汇聚。
3. **光纤节省**：CPRI 恒定速率占满光纤，eCPRI 统计复用 + 前传共享（CPRI→eCPRI
   转换后多个 RRU 可共享一根光纤）。
4. **国产化替代**：紫光同创 FPGA 替代 Xilinx/Altera，做协议网关是典型落地场景。

### 答辩可以讲的技术亮点（都是本 demo 涉及的）
- 跨时钟域设计（Gray FIFO + 两级同步器 + async_reg + false_path）。
- 协议状态机设计（CPRI 解帧、eCPRI 封包）。
- 可综合性（RTL 是可综合的，区别于行为模型）。
- 验证方法学（自校验 testbench + 自动判 PASS/FAIL + 波形调试）。
- 工程踩坑（组合反馈环导致仿真死锁、FIFO 满判断用 _next 的错误、
  line_valid=0 时输出残留导致 FIFO 误写——这些真实 bug 的排查过程本身就是亮点）。

---

## 附：调试时记的真实 bug（按发现顺序）

这些是把这个 demo 跑通时真实遇到并修复的问题，记录下来既是项目资产，也是答辩素材：

1. **`always @(posedge clk or negedge clk)`**：异步复位写成同名时钟边沿（笔误），
   应为 `negedge rst_n`。
2. **CDC FIFO 组合反馈环**：满判断用 `wr_ptr_gray_next`，而 `_next` 依赖 `!wr_full`，
   形成组合环导致仿真零时间死循环。修法：满判断用寄存后的 `wr_ptr_gray`。
3. **声明顺序**：`rd_ptr_gray` 先用后声明，elaboration 报错。修法：把读指针声明提到前面。
4. **ecpri_tx 预读错位**：手写"提前一拍预读 FIFO"的时序算错，导致 IQ 字逐包累积偏移。
   修法：改成「读/发解耦」——先连续读 15 字进本地 buffer，再慢慢发字节。
5. **ecpri_tx fifo_rd_en 寄存器延迟**：rd_en 用非阻塞赋值导致首字错位。
   修法：rd_en 改成组合输出（assign）。
6. **cpri_rx 输出残留**：`else if(line_valid)` 当 line_valid=0 时整块跳过，
   `iq_word_valid` 残留为 1，导致 FIFO 被**持续写入陈旧数据**（最难查的一个，
   表现为多包时数据全错）。修法：默认值清零放在 line_valid 判断之外。
7. **testbench 驱动竞争**：BFM 在 `@(posedge clk)` 后阻塞赋值，导致 DUT 采样到旧值。
   修法：改用 `@(negedge clk)` 驱动。

每个 bug 的排查都用到了波形 dump + 分阶段最小化复现，这套方法论本身就是工程能力。
