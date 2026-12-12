.pragma library

function normalized(value) {
    const text=String(value).trim()
    return /^(true|on)$/i.test(text)?"1":/^(false|off)$/i.test(text)?"0":text.toLowerCase()
}
// Compare decimal engineering values without dropping low digits of a 64-bit PLC register.
function decimal(text){
    const match=/^([+-]?)(?:(\d+)(?:\.(\d*))?|\.(\d+))(?:e([+-]?\d+))?$/i.exec(String(text).trim())
    if(!match)return null
    const whole=match[2]||"",all=whole+(match[3]||match[4]||"")
    const start=all.search(/[1-9]/)
    if(start<0)return {sign:0,digits:"0",order:1}
    const exp=Number(match[5]||0)
    if(!Number.isSafeInteger(exp) || Math.abs(exp)>308)return null
    return {sign:match[1]==="-"?-1:1,digits:all.slice(start).replace(/0+$/,""),order:whole.length-start+exp}
}
function displayDecimal(value,precision){
    if(value===undefined || value===null)return null
    const text=String(value),places=Math.min(6,Math.max(0,Number(precision)||0))
    if(!places)return text
    const d=decimal(text)
    if(!d)return text
    const whole=d.order<=0?"0":d.digits.slice(0,d.order).padEnd(d.order,"0")
    const fraction=("0".repeat(Math.max(0,-d.order))+d.digits.slice(Math.max(0,d.order))).padEnd(places,"0")
    const kept=(whole+fraction.slice(0,places)).split(""),rest=fraction.slice(places)
    if(rest && (rest[0]>"5" || rest[0]==="5" && (/[1-9]/.test(rest.slice(1)) || Number(kept[kept.length-1])%2))){
        let i=kept.length-1
        while(i>=0 && kept[i]==="9"){kept[i]="0";i--}
        if(i<0)kept.unshift("1");else kept[i]=String(Number(kept[i])+1)
    }
    const fixed=kept.join("")
    return (d.sign<0 && /[1-9]/.test(fixed)?"-":"")+fixed.slice(0,-places)+"."+fixed.slice(-places)
}
function compare(a,b) {
    a=normalized(a);b=normalized(b)
    const x=decimal(a),y=decimal(b)
    if(x && y){
        if(x.sign!==y.sign)return x.sign-y.sign
        const n=x.order-y.order || (x.digits<y.digits?-1:x.digits>y.digits?1:0)
        return x.sign*n
    }
    return a===b?0:a<b?-1:1
}
var operators=["bitSet","bitClear","==","!=","<",">","on","off","<=",">="]
var labels={bitSet:"第 N 位 = 1",bitClear:"第 N 位 = 0",on:"接通 ON",off:"断开 OFF"}
function options(kind){
    const items=kind==="Bool"?["on","off"]:kind==="String"||kind==="Hex"?["==","!="]:
        (/^(U?Int)/.test(kind||"")?["bitSet","bitClear"]:[]).concat(["==","!=","<","<=",">",">="])
    return items.map(key=>({key:key,label:labels[key]||key}))
}
// Extract a bit without reducing a 64-bit PLC word to a JavaScript Number.
function bitAt(text,index){
    if(!/^[+-]?\d+$/.test(text)||!/^\d+$/.test(index)||Number(index)>63)return null
    let digits=text.replace(/^[+-]/,"").split("").map(Number),negative=text[0]==="-"&&digits.some(v=>v!==0)
    if(negative)for(let i=digits.length-1;i>=0;i--){
        if(digits[i]>0){digits[i]--;break}
        digits[i]=9
    }
    let carry
    for(let i=0;i<=Number(index);i++){
        carry=0
        for(let j=0;j<digits.length;j++){const n=10*carry+digits[j];digits[j]=Math.floor(n/2);carry=n%2}
    }
    return negative?!carry:!!carry
}
function triggered(value,rule) {
    if(value===undefined || value===null || String(value).trim()==="" || value==="--")return null
    const v=String(value).trim(),op=rule.op,o=String(rule.threshold??"").trim()
    if(op==="bitSet" || op==="bitClear"){
        const bit=bitAt(v,o); return bit===null?null:op==="bitSet"?bit:!bit
    }
    if(op==="on" || op==="off"){
        const d=decimal(v),on=/^(true|on)$/i.test(v)?true:/^(false|off)$/i.test(v)?false:d?d.sign!==0:null
        return on===null?null:op==="on"?on:!on
    }
    if(op==="==" || op==="!="){
        const equal=compare(v,o)===0 || v.toLowerCase()===o.toLowerCase()
        return op==="=="?equal:!equal
    }
    if(!decimal(v) || !decimal(o))return null
    const n=compare(v,o)
    return ({"<":n<0,"<=":n<=0,">":n>0,">=":n>=0})[op]??null
}
