# DisplayPort 1.4 TX / RX IP

面向 FPGA 的 DisplayPort 1.4a（SST）发送与接收 IP 核。主链路采用
**pre-8b/10b** 边界：IP 输出/接收加扰后的 8-bit 符号与 K 标志，8b/10b
编解码由厂商 GT 或外部可选模块完成，便于在不同 FPGA PHY 之间复用同一套
链路与视频逻辑。

## 特性总览

| 类别 | 特性 |
|---|---|
| 协议与链路 | DP 1.4a SST；1 / 2 / 4 lane；RBR / HBR / HBR2 / HBR3 速率码；8b/10b 外置；加扰/解扰；SR 重同步；TPS1–4（TPS4 raw 旁路）；CR/EQ 训练、调节请求、重试与速率/lane 回退 |
| 视频发送 | 原生 VGA 时序输入（独立 `vid_pix_clk`，HS/VS/DE/像素连续）；PPC = 1 / 2 / 4（每时钟 1–4 像素，带 `pix_cnt`）；RGB / YCbCr 4:4:4；8 / 10 / 12 / 16 bpc；MSA / VB-ID；TU 打包（FS/FE/填充、BS/BF 行结束、BE）；行缓冲支持装载与发射重叠，1080p 下保持持续输出；输入异步 FIFO 不反压视频源 |
| 视频接收 | MSA / VB-ID 解析；多 lane 行/像素解包；基于 MSA 的时序再生；AXI4-Stream 视频输出（`tuser`=SOF、`tlast`=EOL，支持反压）；MSA 时序 / MISC0 / Mvid / Nvid 状态输出 |
| 流时钟恢复 | Mvid/Nvid 按 DP 2.0 §2.2.3 由像素时钟与链路符号时钟之比生成（Nvid=32768）；RX 用 Mvid/Nvid 恢复像素时钟并使能时序再生 |
| AUX / DPCD | 三线 AUX PHY；源端 AUX master / Sink AUX slave；native AUX 事务；DPCD 0x000–0x2FF 子集；I2C-over-AUX EDID（基块 + CEA-861 扩展 + DisplayID 扩展，段地址 0x30，逐块校验和） |
| HPD | HPD 插入/拔出检测、去抖、IRQ_HPD 脉冲；IRQ 后读取 DPCD 链路状态并触发重新训练 |
| 时钟域 | 像素时钟域（视频输入）、控制时钟域（AUX/DPCD/训练/HPD）、PHY 符号时钟域（主链路视频）；跨域异步 FIFO 与同步器 |
| PHY 适配 | 厂商无关 pre-8b/10b 适配器；连续链路 BF（K28.3）空闲填充；AMD GTH/GTY（gtwiz）、Intel Native PHY、Lattice LSC 映射 |
| 状态与可观测 | `link_up`、训练图样、视频使能；RX 侧 MSA 时序、MISC0、VB-ID、DPCD 能力/链路状态、lane 状态、符号错误计数、调节请求 |

## 顶层接口

### 发送端 `dp_tx_top`

**视频输入（像素时钟域）**

| 信号 | 方向 | 说明 |
|---|---|---|
| `vid_pix_clk` | in | 像素时钟 |
| `vid_hsync` / `vid_vsync` / `vid_de` | in | 标准视频同步与数据有效 |
| `vid_pixel[PPC*48-1:0]` | in | 每时钟最多 4 个像素（固定 4×48-bit 槽位） |
| `vid_pix_cnt[2:0]` | in | 本时钟有效像素数 1..PPC |

**控制与板级**

| 信号 | 方向 | 说明 |
|---|---|---|
| `clk` / `rst` | in | 控制时钟与复位 |
| `phy_clk` | in | PHY 符号时钟 |
| `aux_rx` / `aux_tx` / `aux_oe` | — | 三线 AUX |
| `hpd_in` | in | HPD 输入 |
| `hpd_present` / `hpd_irq` | out | HPD 状态与 IRQ 指示 |

**主链路输出（pre-8b/10b）**

| 信号 | 方向 | 说明 |
|---|---|---|
| `tx_data[LANES*8-1:0]` | out | 每 lane 一个加扰后 8-bit 符号 |
| `tx_k[LANES-1:0]` | out | K 字符标志 |
| `tx_valid` | out | 符号有效 |
| `tx_raw[LANES*10-1:0]` / `tx_raw_sel` | out | TPS4 raw 符号旁路 |
| `tx_disp_rst` | out | 外部编码器运行不一致性复位 |

状态输出包括 `link_up`、`training_pattern`、`video_enable`、`frame_done`、
`busy`、`blank_active`，以及源端读取到的 EDID 内容与校验结果。

### 接收端 `dp_rx_top`

**主链路输入（pre-8b/10b）**

| 信号 | 方向 | 说明 |
|---|---|---|
| `rx_data[LANES*8-1:0]` / `rx_k` | in | GT 解码后的符号与 K |
| `rx_code_err` / `rx_disp_err` | in | GT 解码错误标志 |
| `rx_raw[LANES*10-1:0]` / `rx_valid` | in | 原始 10-bit 链路与有效 |
| `phy_clk` | in | PHY 符号时钟 |

**AUX / HPD / Sink 配置**

`aux_rx` / `aux_tx` / `aux_oe`、`hpd_out`、`irq_req`；
`sink_max_rate`、`sink_max_lanes`、`sink_tps3`、`sink_tps4` 为 Sink 能力配置。

**视频输出（AXI4-Stream）**

| 信号 | 方向 | 说明 |
|---|---|---|
| `m_axis_vid_tvalid` / `tready` | — | 视频流握手 |
| `m_axis_vid_tdata[3*BPC-1:0]` | out | 像素数据 |
| `m_axis_vid_tuser` / `tlast` | out | SOF / EOL |

状态输出包括 `link_up`、`misc0`、`rx_vbid`、DPCD 能力与链路配置、
`lane_status`、`align_done`、`adjust_req`、`sym_err_count`、`training_pattern`，
以及恢复的 MSA 全部时序字段、Mvid/Nvid。

### 回环顶层 `dp_loopback_top`

集成 TX、RX 与内部 AUX 回环，用于板内自环与系统联调。

## 关键参数

| 参数 | 取值 | 说明 |
|---|---|---|
| `LANES` | 1 / 2 / 4 | 主链路 lane 数 |
| `BPC` | 8 / 10 / 12 / 16 | 每分量位深 |
| `PPC` | 1 / 2 / 4 | 每像素时钟像素数 |
| `H_ACTIVE` / `V_ACTIVE` | 可配置 | 有效分辨率（支持 1920×1080） |
| `H_TOTAL` / `V_TOTAL` | 可配置 | 帧时序总长 |
| `H_START` / `V_START` | 可配置 | MSA 有效起始位置 |
| `H_SYNC_WIDTH` / `V_SYNC_WIDTH` | 可配置 | MSA 同步宽度 |
| `HSP` / `VSP` | 0 / 1 | MSA 同步极性 |
| `PIXEL_CLK_HZ` / `LS_CLK_HZ` | 可配置 | 像素时钟 / 链路符号时钟频率（用于 Mvid/Nvid） |
| `MISC0` / `MISC1` | 可配置 | MSA 颜色格式字段（色深位自动生成） |
| `VBID` / `MAUD` | 可配置 | VB-ID 低 7 位与音频时间戳 |
| `SRC_MAX_RATE` / `SRC_MAX_LANES` | 0–3 / 1–4 | 源端支持的最高速率与 lane 数 |
| `TU_SIZE` / `VALID_ROWS` | 可配置 | TU 长度与每 TU 有效行数 |
| `FIFO_DEPTH` / `RXFC_DEPTH` | 可配置 | 视频输入 / RX 帧缓冲深度 |
| `CLK_HZ` | 可配置 | 控制时钟频率（AUX/训练时序换算） |

## PHY 边界与集成

| 方向 | 信号 | 说明 |
|---|---|---|
| TX | `tx_data` / `tx_k` / `tx_valid` | 8-bit 符号 + K |
| TX | `tx_raw` / `tx_raw_sel` | TPS4 raw 10-bit 旁路 |
| TX | `tx_disp_rst` | 外部 8b/10b 编码器 RD 复位 |
| RX | `rx_data` / `rx_k` | GT 解码符号 |
| RX | `rx_code_err` / `rx_disp_err` | GT 解码错误 |
| RX | `rx_raw` / `rx_valid` | 原始 10-bit 链路 |

- 8b/10b 不在 IP 内；可使用厂商 GT 内置编码器，或可选外部
  `dp_8b10b_enc_lanes` / `dp_8b10b_dec_lanes`。
- `rtl/phy` 提供厂商映射层：AMD GTH/GTY（gtwiz 用户接口）、Intel Native PHY、
  Lattice LSC；IP 无有效符号时以 BF 填充，保持真实链路连续发送。
- 当前 IP 每 lane 每时钟 1 个符号（SPL=1）；更宽的 GT 数据通路需外加 gearbox。
- 速率切换、lane 极性、均衡与 DRP 配置由板级 PHY 控制器负责；TPS4 raw 需
  关闭 PHY 内部 8b/10b 并使用 10-bit 数据通路。

## 可选配套模块

以下模块已纳入 RTL 编译检查，但不在默认 4:4:4 顶层通路内，属可选/路线图集成项：

- 音频 SDP：LPCM Audio_Stream / TimeStamp / InfoFrame 打包与解析、
  RS(15,13) ECC、音频时钟恢复。
- VSC SDP 打包/解析。
- YCbCr 4:2:2 / 4:2:0 打包与解包。
- 动态 TU 打包、TX 偏斜 / RX 去偏斜。
