# From Zeitlos, for simulation

Ours (Lone Dynamics), copied unchanged from Zeitlos's rtl/tb at commit
`b62a74b`:

| File | What |
|---|---|
| `ddr3_model.v` | a model of the DDR3 part at its pins that keeps the part's timing rules in picoseconds and counts what breaks them |
| `ddr3_phy_sim.v` | a behavioural PHY between Zeitlos's controller and that model |
| `tb_ddr3.v` | Zeitlos's bench of its controller |

`make check-ddr3-eng` runs the bench on the copy of the controller in
`shell/ext/zeitlos/ddr3/`, and then runs mach65's engine
(`shell/rtl/sh_ddr3mem.v`) against the same model by way of
`sim/ddr3_phy_zmodel.v`.
