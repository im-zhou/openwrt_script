#!/usr/bin/env bash
# H29K managed SDIO fix
# 由 AIC8800 的 Hooks/Prepare/Post 调用，只处理 SDIO 源码。
set -euo pipefail
file=${1:?缺少 PKG_BUILD_DIR}/src/SDIO/driver_fw/driver/aic8800/aic8800_fdrv/rwnx_main.c
[[ -f $file && ! -L $file ]] || { echo "[H29K AIC8800] 找不到常规文件 $file" >&2; exit 1; }

sta=$(cat <<'C'
	/* A managed interface has one peer, stored separately from AP clients. */
	if (RWNX_VIF_TYPE(rwnx_vif) == NL80211_IFTYPE_STATION) {
		if (idx != 0)
			return -ENOENT;

		sta = READ_ONCE(rwnx_vif->sta.ap);
		if (!sta)
			return -ENOENT;

		ether_addr_copy(mac, sta->mac_addr);
		return rwnx_fill_station_info(sta, rwnx_vif, sinfo);
	}
C
)
wrapper=$(cat <<'C'
static int h29k_sta_only_dump(struct wiphy *wiphy, struct net_device *dev,
			       int idx, u8 *mac, struct station_info *sinfo)
{
	struct rwnx_vif *vif = netdev_priv(dev);

	if (RWNX_VIF_TYPE(vif) != NL80211_IFTYPE_STATION)
		return -ENOENT;
	return rwnx_cfg80211_dump_station(wiphy, dev, idx, mac, sinfo);
}
C
)

# 保留原行供输出。所有结构和插入点都通过校验后才替换源码。
tmp=$(mktemp "$file.XXXXXXXX")
trap 'rm -f -- "$tmp"' EXIT
LC_ALL=C awk -v sta="$sta" -v wrapper="$wrapper" -v newline="$(tail -c 1 "$file" | wc -l)" '
function stop(reason) {
    print "[H29K AIC8800] " reason "，请核对新版驱动，未强行套用补丁" > "/dev/stderr"
    exit 1
}

# 只用实际代码定位，跳过注释、字符串、字符常量及嵌套的 #if 0。
function code(s,    out, pos, token) {
    while (length(s)) {
        if (comment) {
            pos = index(s, "*/")
            if (!pos) break
            s = substr(s, pos + 2)
            comment = 0
        } else if (match(s, /\/[\/*]|"(\\.|[^"\\])*"|\047(\\.|[^\047\\])*\047/)) {
            out = out substr(s, 1, RSTART - 1) " "
            token = substr(s, RSTART, 2)
            if (token == "//") break
            if (token == "/*") comment = 1
            s = substr(s, RSTART + RLENGTH)
        } else {
            out = out s
            break
        }
    }
    if (skip) {
        if (out ~ /^[ \t]*#[ \t]*if(n?def)?([^[:alnum:]_]|$)/) skip++
        else if (out ~ /^[ \t]*#[ \t]*endif([^[:alnum:]_]|$)/) skip--
        else if (skip == 1 && out ~ /^[ \t]*#[ \t]*(else|elif)([^[:alnum:]_]|$)/) skip = 0
        return ""
    }
    if (out ~ /^[ \t]*#[ \t]*if[ \t]+0[ \t]*$/) { skip = 1; return "" }
    return out
}

{
    raw[NR] = $0
    sub(/\r$/, "")
    line = code($0)
    flat = line
    gsub(/[[:space:]]/, "", flat)
    if (flat == "") next
    source = source flat

    # 按声明找到函数和操作表，排除前向声明，不依赖固定行号。
    if (!section && line ~ /^static([ \t]|$)/) { start = NR; decl = "" }
    if (start) {
        decl = decl flat
        if (decl !~ /[;{]/) next
        if (decl ~ /^staticintrwnx_cfg80211_dump_station\([^;{}]*\)\{/) section = "dump"
        else if (decl ~ /^static(const)?structcfg80211_opsrwnx_cfg80211_ops=\{/) section = "ops"
        else if (decl ~ /^staticvoidrwnx_enable_mesh\([^;{}]*\)\{/) section = "mesh"
        if (section) {
            first[section] = start
            count[section]++
            flat = substr(decl, index(decl, "{") + 1)
        }
        start = 0
    }
    if (!section) next
    body[section] = body[section] flat
    # 不在延续到下一行的注释中插入代码。
    if (!comment && section == "dump" && flat == "inti=0;") { anchor = NR; anchors++ }
    if (!comment && section == "ops" && flat == ".get_station=rwnx_cfg80211_get_station,") {
        get = NR
        getters++
    }
    if (line ~ /^}/) {
        if (section != "ops" || flat == "};") last[section] = NR
        section = ""
    }
}

END {
    if (count["dump"] != 1 || !last["dump"]) stop("dump_station 结构已改变")
    if (count["ops"] != 1 || !last["ops"]) stop("cfg80211_ops 结构已改变")
    fn = body["dump"]
    ops = body["ops"]
    mesh = body["mesh"]
    fixed = (fn ~ /NL80211_IFTYPE_STATION/ && fn ~ /->sta\.ap/ && fn ~ /idx/ && fn ~ /mac/ &&
             fn ~ /rwnx_(fill_station_info|cfg80211_get_station)\(/)
    if (!fixed) {
        old = "structrwnx_vif*rwnx_vif=netdev_priv(dev);structrwnx_sta*sta_iter,*sta=NULL;inti=0;"
        old = old "list_for_each_entry(sta_iter,&rwnx_vif->ap.sta_list,list){"
        if (index(fn, old) != 1 || fn ~ /->sta\.ap|NL80211_IFTYPE_STATION/) stop("无法识别 STA 查询逻辑")
        if (!index(fn, "rwnx_fill_station_info(sta,rwnx_vif,sinfo)")) stop("统计接口已改变")
        if (anchors != 1) stop("找不到唯一的补丁位置")
    }

    # 原版只在启用 Mesh 时注册回调。保留该路径，默认回调仅处理 STA。
    if (ops ~ /\.dump_station=/) {
        if (ops !~ /\.dump_station=(rwnx_cfg80211_dump_station|h29k_sta_only_dump),/ ||
            gsub(/\.dump_station=/, "", ops) != 1)
            stop("上游改用了其他 dump_station 回调")
    } else {
        reg = index(mesh, "rwnx_cfg80211_ops.dump_station=rwnx_cfg80211_dump_station;")
        gate = index(mesh, "if(!rwnx_mod_params.mesh)return;")
        if (count["mesh"] != 1 || !last["mesh"] || !reg ||
            gsub(/rwnx_cfg80211_ops\.dump_station=/, "", source) != 1) stop("无法确定 dump_station 注册路径")
        if (gate && gate < reg) {
            if (getters != 1 || source ~ /h29k_sta_only_dump/ || last["dump"] >= first["ops"])
                stop("无法安全添加 STA 回调")
            wrap = 1
        } else if (index(substr(mesh, 1, reg - 1), "if(")) stop("无法确认新回调是否无条件注册")
    }
    if (fixed && !wrap) exit
    if (raw[anchor] ~ /\r$/) gsub(/\n/, "\r\n", sta)
    if (raw[first["ops"]] ~ /\r$/) gsub(/\n/, "\r\n", wrapper)
    for (i = 1; i <= NR; i++) {
        eol = raw[i] ~ /\r$/ ? "\r\n" : "\n"
        if (wrap && i == first["ops"]) printf "%s%s%s", wrapper, eol, eol
        printf "%s%s", raw[i], (i < NR || newline ? "\n" : "")
        if (!fixed && i == anchor) printf "%s%s%s", sta, eol, eol
        if (wrap && i == get) printf "\t.dump_station = h29k_sta_only_dump,%s", eol
    }
}
' "$file" > "$tmp"

if [[ -s $tmp ]]; then
    chmod --reference="$file" "$tmp"
    mv -- "$tmp" "$file"
    echo "[H29K AIC8800] 已补齐 STA 站点枚举和回调注册"
else
    echo "[H29K AIC8800] 已有 STA 枚举和回调注册，跳过补丁"
fi
