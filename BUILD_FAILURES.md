# Standard firmware build failure records

> Scope: runs on `main` for `.github/workflows/release.yml` (standard firmware) or `.github/workflows/preflight.yml` with conclusion exactly `failure`. Cancelled, skipped, successful, and Docker runs are excluded.
> Snapshot: 2026-12-26. All 247 runs returned by the Actions API across pages 1–3 were checked.

## Summary

- Standard release failures: **82**
- Preflight failures: **53**
- Total failure records: **135**
- Successful standard baseline preserved: [run #220](https://github.com/ywk20190318/ac-openwrt/actions/runs/51806326654), commit `298f5c28ded5d1ea92e40f2101900ba3cdbc06f6`.

## Confirmed failure signatures from inspected logs

### 1. Required NSS/PPPoE package missing from image manifest

Observed in standard release runs #214 and #213:

```text
Required NSS/PPPoE package is missing from image manifest: kmod-qca-nss-drv-pppoe
##[error]Process completed with exit code 1.
```

Post-build image-manifest validation failed because the required `kmod-qca-nss-drv-pppoe` entry was absent from the generated manifest.

### 2. qca-nss-ecm incompatible with Linux 6.18 conntrack notifier API

Observed in standard release runs #204 and #203:

```text
error: passing argument 2 of 'nf_conntrack_register_notifier' from incompatible pointer type
expected 'struct notifier_block *' but argument is of type 'struct nf_ct_event_notifier *'
error: too few arguments to function 'nf_conntrack_unregister_notifier'
ERROR: package/qca-nss/qca-nss-ecm failed to build.
##[error]Process completed with exit code 2.
```

This indicates source/API incompatibility between qca-nss-ecm and the Linux 6.18.55 conntrack notifier declarations.

### 3. Preflight source/config marker check fails

Observed in preflight run #72:

```text
grep -q 'disable_firewall4_nft_offload_dependency' nn6000v2/scripts/system.sh
##[error]Process completed with exit code 1.
```

The preflight shell runs with `set -e`; the required-text check returned non-zero and stopped validation. The inspected log does not print a custom explanatory message for this failed grep.

## Standard release failure runs

| Run | Date (UTC) | Commit |
|---:|---|---|
| [#82](https://github.com/ywk20190318/ac-openwrt/actions/runs/49468326658) | 2026-12-15 | `5caf7030c22a` |
| [#83](https://github.com/ywk20190318/ac-openwrt/actions/runs/49468346217) | 2026-12-15 | `4afefe0af13f` |
| [#84](https://github.com/ywk20190318/ac-openwrt/actions/runs/49468566989) | 2026-12-15 | `0b5cc8a8037d` |
| [#108](https://github.com/ywk20190318/ac-openwrt/actions/runs/49470505294) | 2026-12-15 | `a3f03b99ab66` |
| [#110](https://github.com/ywk20190318/ac-openwrt/actions/runs/49470654884) | 2026-12-15 | `09b3bc2cbc72` |
| [#111](https://github.com/ywk20190318/ac-openwrt/actions/runs/49470768448) | 2026-12-15 | `112939b58df4` |
| [#117](https://github.com/ywk20190318/ac-openwrt/actions/runs/49471963787) | 2026-12-15 | `dc297f12f447` |
| [#121](https://github.com/ywk20190318/ac-openwrt/actions/runs/49478307468) | 2026-12-15 | `ccd27ef440ea` |
| [#122](https://github.com/ywk20190318/ac-openwrt/actions/runs/49709790662) | 2026-12-16 | `ccd27ef440ea` |
| [#123](https://github.com/ywk20190318/ac-openwrt/actions/runs/49792494174) | 2026-12-16 | `fc12fc43b69e` |
| [#124](https://github.com/ywk20190318/ac-openwrt/actions/runs/49798061929) | 2026-12-16 | `5d459feafbf0` |
| [#127](https://github.com/ywk20190318/ac-openwrt/actions/runs/49798296500) | 2026-12-16 | `babb5922e9d1` |
| [#128](https://github.com/ywk20190318/ac-openwrt/actions/runs/49809002527) | 2026-12-16 | `ad190784656a` |
| [#131](https://github.com/ywk20190318/ac-openwrt/actions/runs/49811604479) | 2026-12-16 | `6f1644525a6d` |
| [#132](https://github.com/ywk20190318/ac-openwrt/actions/runs/49814415728) | 2026-12-16 | `189627e3a22c` |
| [#133](https://github.com/ywk20190318/ac-openwrt/actions/runs/49814962711) | 2026-12-16 | `9da97a7bdc8c` |
| [#134](https://github.com/ywk20190318/ac-openwrt/actions/runs/49820147658) | 2026-12-16 | `ade23cef3151` |
| [#135](https://github.com/ywk20190318/ac-openwrt/actions/runs/49823143051) | 2026-12-16 | `019524a8ae44` |
| [#137](https://github.com/ywk20190318/ac-openwrt/actions/runs/49823190671) | 2026-12-16 | `b9646847e7a7` |
| [#139](https://github.com/ywk20190318/ac-openwrt/actions/runs/49823468571) | 2026-12-16 | `857c9fd5c553` |
| [#140](https://github.com/ywk20190318/ac-openwrt/actions/runs/49926025240) | 2026-12-16 | `857c9fd5c553` |
| [#141](https://github.com/ywk20190318/ac-openwrt/actions/runs/49979477385) | 2026-12-17 | `857c9fd5c553` |
| [#142](https://github.com/ywk20190318/ac-openwrt/actions/runs/50067146137) | 2026-12-17 | `40037675502c` |
| [#144](https://github.com/ywk20190318/ac-openwrt/actions/runs/50067400570) | 2026-12-17 | `396528878593` |
| [#145](https://github.com/ywk20190318/ac-openwrt/actions/runs/50067591489) | 2026-12-17 | `f316a19b2b53` |
| [#146](https://github.com/ywk20190318/ac-openwrt/actions/runs/50072125858) | 2026-12-17 | `4af025b48402` |
| [#147](https://github.com/ywk20190318/ac-openwrt/actions/runs/50072134389) | 2026-12-17 | `58586a7db36f` |
| [#148](https://github.com/ywk20190318/ac-openwrt/actions/runs/50077169691) | 2026-12-17 | `a82591749978` |
| [#149](https://github.com/ywk20190318/ac-openwrt/actions/runs/50081634098) | 2026-12-17 | `40052a59bef0` |
| [#150](https://github.com/ywk20190318/ac-openwrt/actions/runs/50081640523) | 2026-12-17 | `c15852446f9f` |
| [#151](https://github.com/ywk20190318/ac-openwrt/actions/runs/50147939604) | 2026-12-17 | `c15852446f9f` |
| [#152](https://github.com/ywk20190318/ac-openwrt/actions/runs/50219980572) | 2026-12-18 | `c15852446f9f` |
| [#153](https://github.com/ywk20190318/ac-openwrt/actions/runs/50307408419) | 2026-12-18 | `01856555b7f1` |
| [#154](https://github.com/ywk20190318/ac-openwrt/actions/runs/50307414556) | 2026-12-18 | `bc5198f0a8fc` |
| [#155](https://github.com/ywk20190318/ac-openwrt/actions/runs/50314437522) | 2026-12-18 | `df487220dccc` |
| [#156](https://github.com/ywk20190318/ac-openwrt/actions/runs/50317697160) | 2026-12-18 | `df487220dccc` |
| [#158](https://github.com/ywk20190318/ac-openwrt/actions/runs/50317713610) | 2026-12-18 | `6999f476b221` |
| [#159](https://github.com/ywk20190318/ac-openwrt/actions/runs/50320299034) | 2026-12-18 | `02470769e62c` |
| [#162](https://github.com/ywk20190318/ac-openwrt/actions/runs/50321062737) | 2026-12-18 | `fdcb93b3294f` |
| [#163](https://github.com/ywk20190318/ac-openwrt/actions/runs/50321672148) | 2026-12-18 | `d02547419e9b` |
| [#164](https://github.com/ywk20190318/ac-openwrt/actions/runs/50321680649) | 2026-12-18 | `dc9867b5f751` |
| [#165](https://github.com/ywk20190318/ac-openwrt/actions/runs/50321778548) | 2026-12-18 | `45d16a603b9e` |
| [#166](https://github.com/ywk20190318/ac-openwrt/actions/runs/50498071149) | 2026-12-19 | `75cb3237edf6` |
| [#167](https://github.com/ywk20190318/ac-openwrt/actions/runs/50498080464) | 2026-12-19 | `16074e15e1d6` |
| [#168](https://github.com/ywk20190318/ac-openwrt/actions/runs/50498102406) | 2026-12-19 | `5cb3e0a40550` |
| [#169](https://github.com/ywk20190318/ac-openwrt/actions/runs/50498135434) | 2026-12-19 | `51a2daa77e22` |
| [#170](https://github.com/ywk20190318/ac-openwrt/actions/runs/50498507435) | 2026-12-19 | `c54c2bb23259` |
| [#171](https://github.com/ywk20190318/ac-openwrt/actions/runs/50498528154) | 2026-12-19 | `5a7ddd1e909b` |
| [#172](https://github.com/ywk20190318/ac-openwrt/actions/runs/50498592342) | 2026-12-19 | `533a54e062b8` |
| [#173](https://github.com/ywk20190318/ac-openwrt/actions/runs/50498633039) | 2026-12-19 | `2bfa614410c7` |
| [#174](https://github.com/ywk20190318/ac-openwrt/actions/runs/50499770955) | 2026-12-19 | `6292eef5cf46` |
| [#175](https://github.com/ywk20190318/ac-openwrt/actions/runs/50501228827) | 2026-12-19 | `0b11f2cbebfe` |
| [#176](https://github.com/ywk20190318/ac-openwrt/actions/runs/50529633785) | 2026-12-19 | `0b11f2cbebfe` |
| [#177](https://github.com/ywk20190318/ac-openwrt/actions/runs/50572683388) | 2026-12-20 | `0b11f2cbebfe` |
| [#178](https://github.com/ywk20190318/ac-openwrt/actions/runs/50583749706) | 2026-12-20 | `8d8c28b96cb8` |
| [#179](https://github.com/ywk20190318/ac-openwrt/actions/runs/50584344387) | 2026-12-20 | `241474e6c1bf` |
| [#180](https://github.com/ywk20190318/ac-openwrt/actions/runs/50634200284) | 2026-12-20 | `241474e6c1bf` |
| [#181](https://github.com/ywk20190318/ac-openwrt/actions/runs/50671138642) | 2026-12-20 | `241474e6c1bf` |
| [#182](https://github.com/ywk20190318/ac-openwrt/actions/runs/50719507612) | 2026-12-21 | `241474e6c1bf` |
| [#183](https://github.com/ywk20190318/ac-openwrt/actions/runs/50776082670) | 2026-12-21 | `69d9eaf93378` |
| [#184](https://github.com/ywk20190318/ac-openwrt/actions/runs/50780946892) | 2026-12-21 | `26dc189253fd` |
| [#185](https://github.com/ywk20190318/ac-openwrt/actions/runs/50783789789) | 2026-12-21 | `d88c71046545` |
| [#186](https://github.com/ywk20190318/ac-openwrt/actions/runs/50790443683) | 2026-12-21 | `f1c5130486bd` |
| [#187](https://github.com/ywk20190318/ac-openwrt/actions/runs/50791928080) | 2026-12-21 | `b4b8692007c0` |
| [#188](https://github.com/ywk20190318/ac-openwrt/actions/runs/50807396593) | 2026-12-21 | `e369637d20b8` |
| [#189](https://github.com/ywk20190318/ac-openwrt/actions/runs/50809558761) | 2026-12-21 | `cf3508d193d4` |
| [#190](https://github.com/ywk20190318/ac-openwrt/actions/runs/50857469410) | 2026-12-21 | `cf3508d193d4` |
| [#191](https://github.com/ywk20190318/ac-openwrt/actions/runs/50971144220) | 2026-12-22 | `438ba1b06980` |
| [#193](https://github.com/ywk20190318/ac-openwrt/actions/runs/50971186619) | 2026-12-22 | `b4dc84db9c60` |
| [#194](https://github.com/ywk20190318/ac-openwrt/actions/runs/50976098095) | 2026-12-22 | `b4dc84db9c60` |
| [#195](https://github.com/ywk20190318/ac-openwrt/actions/runs/51095542067) | 2026-12-22 | `b4dc84db9c60` |
| [#196](https://github.com/ywk20190318/ac-openwrt/actions/runs/51170845738) | 2026-12-22 | `b4dc84db9c60` |
| [#197](https://github.com/ywk20190318/ac-openwrt/actions/runs/51243500622) | 2026-12-23 | `b4dc84db9c60` |
| [#198](https://github.com/ywk20190318/ac-openwrt/actions/runs/51306469166) | 2026-12-23 | `fe7971f2b207` |
| [#199](https://github.com/ywk20190318/ac-openwrt/actions/runs/51306486031) | 2026-12-23 | `2cc0cfff7e0e` |
| [#200](https://github.com/ywk20190318/ac-openwrt/actions/runs/51323063632) | 2026-12-23 | `77cd77dbdbf0` |
| [#201](https://github.com/ywk20190318/ac-openwrt/actions/runs/51342090514) | 2026-12-23 | `a5aab0c3b5fd` |
| [#203](https://github.com/ywk20190318/ac-openwrt/actions/runs/51342104332) | 2026-12-23 | `3cbfde4f660b` |
| [#204](https://github.com/ywk20190318/ac-openwrt/actions/runs/51367667080) | 2026-12-23 | `3cbfde4f660b` |
| [#205](https://github.com/ywk20190318/ac-openwrt/actions/runs/51436609047) | 2026-12-23 | `3cbfde4f660b` |
| [#213](https://github.com/ywk20190318/ac-openwrt/actions/runs/51540449482) | 2026-12-24 | `50b08d304860` |
| [#214](https://github.com/ywk20190318/ac-openwrt/actions/runs/51612816353) | 2026-12-24 | `50b08d304860` |

## Preflight failure runs

| Run | Date (UTC) | Commit |
|---:|---|---|
| [#20](https://github.com/ywk20190318/ac-openwrt/actions/runs/43601505557) | 2026-11-14 | `fd4b645cd016` |
| [#21](https://github.com/ywk20190318/ac-openwrt/actions/runs/43601545470) | 2026-11-14 | `fdb17d4c3e45` |
| [#22](https://github.com/ywk20190318/ac-openwrt/actions/runs/43601770811) | 2026-11-14 | `89373aa208fc` |
| [#23](https://github.com/ywk20190318/ac-openwrt/actions/runs/43601773531) | 2026-11-14 | `ce0fdc8098a3` |
| [#24](https://github.com/ywk20190318/ac-openwrt/actions/runs/43601777032) | 2026-11-14 | `cfba0a12fde3` |
| [#25](https://github.com/ywk20190318/ac-openwrt/actions/runs/43602322352) | 2026-11-14 | `28a797f701e8` |
| [#26](https://github.com/ywk20190318/ac-openwrt/actions/runs/43602325297) | 2026-11-14 | `a9218afad7de` |
| [#27](https://github.com/ywk20190318/ac-openwrt/actions/runs/43602328386) | 2026-11-14 | `cc70a6545646` |
| [#28](https://github.com/ywk20190318/ac-openwrt/actions/runs/43602579060) | 2026-11-14 | `2b5271168b8e` |
| [#29](https://github.com/ywk20190318/ac-openwrt/actions/runs/49458892595) | 2026-12-15 | `2b9df9ea9593` |
| [#30](https://github.com/ywk20190318/ac-openwrt/actions/runs/49459304218) | 2026-12-15 | `a8451d0c12c5` |
| [#31](https://github.com/ywk20190318/ac-openwrt/actions/runs/49459309334) | 2026-12-15 | `01a65233e518` |
| [#32](https://github.com/ywk20190318/ac-openwrt/actions/runs/49459314913) | 2026-12-15 | `1f5830fb4832` |
| [#33](https://github.com/ywk20190318/ac-openwrt/actions/runs/49459377680) | 2026-12-15 | `312512101418` |
| [#34](https://github.com/ywk20190318/ac-openwrt/actions/runs/49459385777) | 2026-12-15 | `0d36a7c8d919` |
| [#35](https://github.com/ywk20190318/ac-openwrt/actions/runs/49459515898) | 2026-12-15 | `bfc5373d7293` |
| [#36](https://github.com/ywk20190318/ac-openwrt/actions/runs/49459522441) | 2026-12-15 | `bb6bcc037b90` |
| [#37](https://github.com/ywk20190318/ac-openwrt/actions/runs/49459528265) | 2026-12-15 | `e52775e0ea22` |
| [#38](https://github.com/ywk20190318/ac-openwrt/actions/runs/49459534960) | 2026-12-15 | `98637228902f` |
| [#39](https://github.com/ywk20190318/ac-openwrt/actions/runs/49459543069) | 2026-12-15 | `061a18aed7a3` |
| [#40](https://github.com/ywk20190318/ac-openwrt/actions/runs/49461203170) | 2026-12-15 | `6858b2640e70` |
| [#41](https://github.com/ywk20190318/ac-openwrt/actions/runs/49461210898) | 2026-12-15 | `909bedfcab39` |
| [#42](https://github.com/ywk20190318/ac-openwrt/actions/runs/49461216869) | 2026-12-15 | `81b84ea9b5cb` |
| [#43](https://github.com/ywk20190318/ac-openwrt/actions/runs/49461264401) | 2026-12-15 | `6a48529bc998` |
| [#44](https://github.com/ywk20190318/ac-openwrt/actions/runs/49461269706) | 2026-12-15 | `1bbd8ada92f4` |
| [#45](https://github.com/ywk20190318/ac-openwrt/actions/runs/49461275980) | 2026-12-15 | `7e57f5a54c47` |
| [#46](https://github.com/ywk20190318/ac-openwrt/actions/runs/49461318209) | 2026-12-15 | `d57e5c2e2885` |
| [#47](https://github.com/ywk20190318/ac-openwrt/actions/runs/49461324566) | 2026-12-15 | `605a68119c7d` |
| [#48](https://github.com/ywk20190318/ac-openwrt/actions/runs/49461330766) | 2026-12-15 | `421f4da91c07` |
| [#49](https://github.com/ywk20190318/ac-openwrt/actions/runs/49461393043) | 2026-12-15 | `2297657655ea` |
| [#50](https://github.com/ywk20190318/ac-openwrt/actions/runs/49461397804) | 2026-12-15 | `0ab730573f77` |
| [#51](https://github.com/ywk20190318/ac-openwrt/actions/runs/49461404717) | 2026-12-15 | `7b6ad35c674d` |
| [#52](https://github.com/ywk20190318/ac-openwrt/actions/runs/49461451985) | 2026-12-15 | `225c245097cd` |
| [#53](https://github.com/ywk20190318/ac-openwrt/actions/runs/49461479239) | 2026-12-15 | `3870d01a4bc2` |
| [#54](https://github.com/ywk20190318/ac-openwrt/actions/runs/49461564307) | 2026-12-15 | `4b830b7837e3` |
| [#55](https://github.com/ywk20190318/ac-openwrt/actions/runs/49461570390) | 2026-12-15 | `354cf1356c25` |
| [#56](https://github.com/ywk20190318/ac-openwrt/actions/runs/49461582733) | 2026-12-15 | `ac3a0b1f0889` |
| [#57](https://github.com/ywk20190318/ac-openwrt/actions/runs/49461638729) | 2026-12-15 | `c43289c21136` |
| [#58](https://github.com/ywk20190318/ac-openwrt/actions/runs/49461644609) | 2026-12-15 | `ed6c0a40a97e` |
| [#59](https://github.com/ywk20190318/ac-openwrt/actions/runs/49461650800) | 2026-12-15 | `e67159285f29` |
| [#60](https://github.com/ywk20190318/ac-openwrt/actions/runs/49465529462) | 2026-12-15 | `b60df9733344` |
| [#61](https://github.com/ywk20190318/ac-openwrt/actions/runs/49465550209) | 2026-12-15 | `c71925b059b9` |
| [#62](https://github.com/ywk20190318/ac-openwrt/actions/runs/49465582080) | 2026-12-15 | `dea4a7d829ff` |
| [#63](https://github.com/ywk20190318/ac-openwrt/actions/runs/49465613517) | 2026-12-15 | `7095b9a8ce01` |
| [#64](https://github.com/ywk20190318/ac-openwrt/actions/runs/49465702213) | 2026-12-15 | `7e5a3ae18c77` |
| [#65](https://github.com/ywk20190318/ac-openwrt/actions/runs/49465868602) | 2026-12-15 | `789fa40f1167` |
| [#66](https://github.com/ywk20190318/ac-openwrt/actions/runs/49466142296) | 2026-12-15 | `b245a2174ece` |
| [#67](https://github.com/ywk20190318/ac-openwrt/actions/runs/49466170014) | 2026-12-15 | `6abf9f4cb945` |
| [#68](https://github.com/ywk20190318/ac-openwrt/actions/runs/49466198221) | 2026-12-15 | `fa0120921316` |
| [#69](https://github.com/ywk20190318/ac-openwrt/actions/runs/49466968034) | 2026-12-15 | `4b9c54601ba6` |
| [#70](https://github.com/ywk20190318/ac-openwrt/actions/runs/49466974507) | 2026-12-15 | `f3b5ebf7eaa8` |
| [#71](https://github.com/ywk20190318/ac-openwrt/actions/runs/49468326714) | 2026-12-15 | `5caf7030c22a` |
| [#72](https://github.com/ywk20190318/ac-openwrt/actions/runs/49468346196) | 2026-12-15 | `4afefe0af13f` |

## Notes

- This file stores concise error signatures and links to original failed runs; it is not a verbatim archive of every full job log.
- Only representative logs were inspected for the signatures above. Do not assume every failed run had the same root cause without checking its linked job log.
- `LICENSE` is intentionally unchanged so the GPL license text remains intact.
- Deleting Actions run records is a separate operation. The available GitHub connection does not expose a delete-workflow-run action.
