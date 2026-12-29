"use strict";
// An invite lives in the URL fragment only. The broker sees a derived room
// identifier and AES-GCM frames, never the input key or a game snapshot.
const bytes = text => new TextEncoder().encode(text);
const hex = data => [...new Uint8Array(data)].map(b=>b.toString(16).padStart(2,"0")).join("");
const random = size => crypto.getRandomValues(new Uint8Array(size));
const joinBytes = (...values) => {
  const result = new Uint8Array(values.reduce((n,v)=>n+v.length,0));
  let p=0;
  for(const v of values){result.set(v,p);p+=v.length}
  return result;
};
function field(text) {
  const v=bytes(text);
  return joinBytes([v.length>>8,v.length&255],v);
}
function frame(type,...parts) {
  const data=joinBytes(...parts), length=[];
  let n=data.length;
  do { length.push((n&127)|(n>=128?128:0));n>>=7 } while(n);
  return joinBytes([type],length,data);
}
async function openTable(invitation,onState,onStatus) {
  const m=invitation.trim().split("#").pop().match(/^W1-([12])-([a-f0-9]{32})$/i);
  if(!m || !crypto.subtle) throw Error("invite");
  const secret=Uint8Array.from(m[2].match(/../g),v=>parseInt(v,16));
  const api=crypto.subtle;
  const hmac=await api.importKey("raw",secret,{name:"HMAC",hash:"SHA-256"},false,["sign"]);
  const derive=tag=>api.sign("HMAC",hmac,bytes("duel-web-v1/"+tag));
  const prefix="balatro-duel/web/"+hex(await derive("topic"))+"/";
  const outKey=await api.importKey("raw",await derive("input"),"AES-GCM",false,["encrypt"]);
  const inKey=await api.importKey("raw",await derive("view"),"AES-GCM",false,["decrypt"]);
  const server=["","wss://broker.emqx.io:8084/mqtt","wss://broker.hivemq.com:8884/mqtt"][+m[1]];
  const client=hex(random(12)), topic=field(prefix+"view");
  let socket, stopped=false, ready=false, last=0, started=0, status="", pending=null, state=null, statusAt=0;
  const update=msg=>{if(msg!==status){status=msg;onStatus(msg)}};
  async function publish(a) {
    if(!ready)return;
    const iv=random(12);
    const encrypted=await api.encrypt({name:"AES-GCM",iv},outKey,bytes(JSON.stringify({...a,client})));
    if(ready && socket.readyState===1)socket.send(frame(48,field(prefix+"input"),iv,new Uint8Array(encrypted)));
  }
  async function receive(b) {
    if(b.length<topic.length+28 || !topic.every((v,i)=>b[i]===v))return;
    const iv=b.slice(topic.length,topic.length+12);
    let msg;
    try{
      const data=await api.decrypt({name:"AES-GCM",iv},inKey,b.slice(topic.length+12));
      msg=JSON.parse(new TextDecoder().decode(data));
    } catch{return}
    if(stopped||msg.client!==client||msg.serial<=(state?.serial||0))return;
    last=Date.now();
    state=msg;
    update("live");
    if(pending && msg.ack>=pending.seq)pending=null;
    onState(msg,!!pending);
  }
  function connect() {
    if(stopped)return;
    started=Date.now();
    update(state?"retry":"connecting");
    const ws=socket=new WebSocket(server,"mqtt");
    ws.binaryType="arraybuffer";
    let buffer=new Uint8Array(0);
    ws.onopen=()=>{if(socket===ws)ws.send(frame(16,field("MQTT"),[4,2,0,30],field(hex(random(10)))))};
    ws.onmessage=e=>{
      if(socket!==ws||stopped)return;
      buffer=joinBytes(buffer,new Uint8Array(e.data));
      while(buffer.length>1){
        let pos=1,size=0,scale=1;
        while(true){
          if(pos>=buffer.length)return;
          const digit=buffer[pos++];
          size+=(digit&127)*scale;
          if(size>131072||pos>5){ws.close();return}
          if(!(digit&128))break;
          scale*=128;
        }
        if(buffer.length<pos+size)return;
        const type=buffer[0], data=buffer.slice(pos,pos+size);
        buffer=buffer.slice(pos+size);
        if(type===32 && data[1]===0)ws.send(frame(130,[0,1],topic,[0]));
        else if(type===144 && data[2]===0){ready=true;publish({op:"hello"})}
        else if(type===48)receive(data);
        else if(type!==208){ws.close();return}
      }
    };
    ws.onclose=()=>{
      if(socket!==ws)return;
      ready=false;
      if(!stopped){update("retry");setTimeout(connect,1200)}
    };
  }
  const timer=setInterval(()=>{
    const n=Date.now();
    if(ready){
      if(n-statusAt>1800){publish({op:"hello"});statusAt=n}
      if(pending)publish(pending);
    }
    if(n-Math.max(last,started)>(ready?12500:6500)){
      update("retry");
      const old=socket;
      ready=false;
      connect();
      old?.close();
    }
  },750);
  connect();
  return {
    act(op,data={}){
      if(!state?.me.enabled||pending||!ready||status!=="live"||Date.now()-last>6500)return;
      pending={...data,phase:state.me.phase,op,rev:state.rev,seq:state.ack+1};
      publish(pending);
      onState(state,true);
    },
    close(){stopped=true;clearInterval(timer);socket?.close()}
  };
}
