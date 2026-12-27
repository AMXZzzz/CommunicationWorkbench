// Pure drawing and measurement functions shared by Qt Canvas and the browser.
function trendTime(ms,precise) {
    const t=new Date(ms);
    const pad=n=>String(n).padStart(2,"0");
    return pad(t.getHours())+":"+pad(t.getMinutes())+(precise?":"+pad(t.getSeconds())+"."+String(t.getMilliseconds()).padStart(3,"0"):"");
}
function trendNumber(n) {
    return n==null?"—":String(Number(Number(n).toPrecision(7)));
}
function trendStamp(data,x,width) {
    if(!data)return 0;
    const fraction=Math.max(0,Math.min(1,(x-74)/(width-88)));
    return Math.round(data.from+(data.until-data.from)*fraction);
}
function trendCursors(data,cursors) {
    if(!data || !cursors.length)return "点击曲线设置 A、B 游标，比较时间差和读数";
    const labels=cursors.map((t,i)=>(i?"B ":"A ")+trendTime(t,true));
    if(cursors.length===2)labels.push("Δt "+(Math.abs(cursors[1]-cursors[0])/1000).toFixed(3)+" s");
    return labels.join("    ");
}
function trendValue(series,t) {
    const list=series.points;
    let a=0,b=list.length;
    while(a<b){
        const i=(a+b)>>1;
        if(list[i][0]<=t)a=i+1;
        else b=i;
    }
    if(!a || t-list[a-1][0]>Math.max(1000,(series.period||0)*3,series.resolution||0))return null;
    return list[a-1][1];
}
function trendEvents(data) {
    const items=[];
    for(const s of data?.series||[])for(const m of s.markers)
        items.push([m[0],trendTime(m[0],true)+" · "+s.name+" · "+m[2]]);
    items.sort((a,b)=>b[0]-a[0]);
    return items.slice(0,3).map(x=>x[1]).join("\n");
}
function plotTrend(ctx,w,h,data,cursors,theme) {
    ctx.clearRect(0,0,w,h);
    if(!data?.series?.length || w<160 || h<90)return;
    const left=74,right=w-14,bottom=h-26;
    const X=t=>left+(right-left)*(t-data.from)/(data.until-data.from);
    function line(x1,y1,x2,y2,color,size){
        ctx.lineWidth=size||1;ctx.strokeStyle=color;
        ctx.beginPath();ctx.moveTo(x1,y1);ctx.lineTo(x2,y2);ctx.stroke();
    }
    function text(value,x,y,color,align){
        ctx.fillStyle=color;ctx.textAlign=align||"left";ctx.fillText(value,x,y);
    }
    ctx.font="12px sans-serif";
    const ticks=w>680?6:3;
    for(let i=0;i<=ticks;i++){
        const t=data.from+(data.until-data.from)*i/ticks;
        const x=X(t);
        line(x,27,x,bottom,theme.grid);
        text(trendTime(t,false),x,bottom+19,theme.muted,i===ticks?"right":i===0?"left":"center");
    }
    const rows=data.series.length;
    data.series.forEach((s,index)=>{
        const top=index*bottom/rows+30,base=(index+1)*bottom/rows-7;
        const ink=theme.colors[index];
        const measure=(cursors.length?cursors.map(t=>trendValue(s,t)):[s.points.length?s.points[s.points.length-1][1]:null]);
        const caption=measure.map(trendNumber).join(" → ")+(s.unit?" "+s.unit:"");
        const maxChars=Math.max(5,Math.floor((w-36-caption.length*7)/12));
        const name=s.device+" · "+s.name;
        text(name.length>maxChars?name.slice(0,maxChars-1)+"…":name,10,top-10,theme.ink);
        text(caption,right,top-10,ink,"right");
        let lo=Infinity,hi=-Infinity;
        for(const p of s.points)if(p[1]!=null){lo=Math.min(lo,p[1]);hi=Math.max(hi,p[1]);}
        if(lo===Infinity){
            text("此时段暂无有效采样",(left+right)/2,(base+top)/2,theme.muted,"center");
        }else{
            if(lo===hi){const pad=Math.max(1,Math.abs(hi)*.01);lo-=pad;hi+=pad;}
            const Y=n=>top+(base-top)*(hi-n)/(hi-lo);
            for(const n of [lo,(lo+hi)/2,hi]){
                line(left,Y(n),right,Y(n),theme.grid);
                const label=trendNumber(n);
                text(label.length>10?n.toExponential(2):label,left-8,Y(n)+4,theme.muted,"right");
            }
            ctx.beginPath();ctx.lineWidth=1.8;ctx.strokeStyle=ink;
            let pen=false;
            for(const p of s.points){
                if(p[1]==null){pen=false;continue;}
                const x=X(p[0]),y=Y(p[1]);
                if(pen)ctx.lineTo(x,y);
                else {ctx.moveTo(x,y);ctx.fillStyle=ink;ctx.fillRect(x-1.5,y-1.5,3,3);}
                pen=true;
            }
            ctx.stroke();
        }
        for(const m of s.markers){
            const color=m[1]===2?theme.write:theme.alarm;
            line(X(m[0]),top,X(m[0]),base,color);
            ctx.fillStyle=color;ctx.fillRect(X(m[0])-2,top,4,4);
        }
    });
    cursors.forEach((t,i)=>{
        const x=X(t);
        line(x,27,x,bottom,theme.ink,1.25);
        text(i?"B":"A",x-3,bottom-10,theme.ink,"right");
    });
}
