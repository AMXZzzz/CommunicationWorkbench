"use strict";

const rawView = (() => {
  let rawVar = "";

  function getRead(key) {
    return state.readings.find((v) => v.key === key);
  }

  function openRaw(v) {
    rawVar = v.key;
    syncFeed();
    render();
  }
  function rawOptions(v) {
    const rev=state.revision,fields=[],values={};
    for(const [key,name] of [["rxStart","接收起始符"],["rxEnd","接收结束符"],["txStart","发送起始符"],["txEnd","发送结束符"]]){
      const [label,input]=field(name,v[key]||"");input.placeholder="HEX 或 text:文本";fields.push(label);values[key]=input;
    }
    for(const [key,name,options] of [["rxHex","接收格式",[["0","UTF-8"],["1","HEX"]]],["txHex","发送格式",[["0","UTF-8"],["1","HEX"]]],["split","按分隔符分条",[["1","开启"],["0","关闭"]]]]){
      const [label,input]=field(name,(key==="split"?v[key]!==false:!!v[key])?"1":"0",options);fields.push(label);values[key]=input;
    }
    const payload=node("textarea");payload.value=v.payload||"";const draft=node("label","待发送数据");draft.append(payload);fields.push(draft);
    dialog("收发设置",fields,()=>{
      const next={...v,payload:payload.value};
      for(const [key,input] of Object.entries(values)){
        if(["rxHex","txHex","split"].includes(key))next[key]=input.value==="1";
        else {const m=input.value;if(!/^text:/i.test(m)&&!/^(?:[\da-f]{2})*$/i.test(m.replace(/\s/g,"")))throw Error("请填写完整 HEX 字节或 text:文本");next[key]=m}
      }
      return configureRows("variables",state.config.variables.map(r=>r.key===v.key?next:r),rev)
    });
  }
  function rawPanel() {
    const v = state.config.variables.find((x) => x.key === rawVar),
      r = state.raw;
    if (!v) {
      rawVar = "";
      syncFeed();
      return variablesView.render();
    }
    panel.append(
      title(
        v.name + " · 自由协议",
        button("返回变量", async () => {
          if (r?.active && r.key === v.key) await act("rawStop", { id: v.key });
          rawVar = "";
          syncFeed();
          render();
        }),
      ),
    );
    const owned = r?.active && r.key === v.key;
    panel.append(
      node("p", (r?.feedback || "未开启") + (owned?" · 已接收 "+(r.bytes||0)+" 字节":"")),
      node("pre", (owned?(v.rxHex?r.hex:r.text):getRead(v.key)?.value) || "等待报文"),
      actions(
        configButton(owned ? "停止收发" : "开始收发", () =>
          act(owned ? "rawStop" : "rawStart", { id: v.key }),
        ),
        configButton("收发设置",()=>rawOptions(v)),
        ...(owned?[configButton("清空显示",()=>act("rawClear",{id:v.key}))]:[]),
        ...(owned?[configButton("发送", () => {
          const [l, i] = field("发送内容", v.payload||""),
            [fl, fi] = field("格式", v.txHex?"hex":"text", ["text", "hex"]);
          const rev = state.revision;
          dialog(
            v.name + " · 发送",
            [l, fl],
            () =>
              act(
                "rawSend",
                {
                  id: v.key,
                  value: i.value,
                  hex: fi.value === "hex",
                  confirmed: true,
                },
                rev,
              ),
            "确认发送",
          );
        })]:[]),
      ),
    );
  }

  async function leave(){
    if (rawVar && state?.raw?.active && state.raw.key===rawVar)
      await api("action",{kind:"rawStop",id:rawVar,revision:state.revision});
    rawVar="";
  }

  return {get key(){return rawVar}, open:openRaw, render:rawPanel, leave, reset(){rawVar=""}};
})();
