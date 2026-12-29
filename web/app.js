"use strict";
const $=id=>document.getElementById(id);
let lang=localStorage.getItem("duel-lang")||(/^ru/i.test(navigator.language)?"ru":"en");
let conn, snapshot, busy=false, mode="idle", selected=[], focus, warned=0;
const t=(ru,en)=>lang==="ru"?ru:en;
const labels=()=>({
  idle:t("Гостевое место","Guest seat"),connecting:t("Подключение…","Connecting…"),retry:t("Повторное подключение…","Reconnecting…"),
  live:t("За столом","Connected"),invalid:t("Проверьте ссылку","Check the invite"),
  lobby:t("Лобби","Lobby"),select:t("Выбор блайнда","Blind select"),shop:t("Магазин","Shop"),pack:t("Набор","Booster pack"),
  play:t("Розыгрыш","In play"),reward:t("Награда","Cash out"),over:t("Матч завершён","Game over")
});
function el(tag,cls,txt){
  const n=document.createElement(tag);
  if(cls)n.className=cls;
  if(txt!=null)n.textContent=txt;
  return n;
}
function btn(label,handler,cls="",disabled=false) {
  const b=el("button",cls,label);
  b.type="button";b.onclick=handler;b.disabled=disabled;
  return b;
}
function cmd(op,label,cls="",id,disabled=false){
  return btn(label,()=>conn.act(op,{cards:selected,id}),cls,busy||!snapshot.me.enabled||mode!=="live"||disabled);
}
const array=x=>Array.isArray(x)?x:[];
const suits={Hearts:"♥",Clubs:"♣",Diamonds:"♦",Spades:"♠"};
const ranks={King:"K",Queen:"Q",Jack:"J",Ace:"A"};
function card(c,kind,own) {
  const hand=kind==="hand", interactive=own&&c.id&&(hand||kind!=="action"||["shop","pack"].includes(snapshot.me.phase));
  const n=el(interactive?"button":"div","piece");
  const picked=own?(hand?selected.includes(c.id):focus===c.id):c.raised;
  const name=c[lang]||c.en||c.set;
  n.append(pixelCard(c));
  if(c.suit && suits[c.suit]){
    const suit=suits[c.suit], rank=ranks[c.rank]||c.rank;
    n.setAttribute("aria-label",rank+suit);
    if(c.key!=="c_base"&&name)n.append(el("small","",name));
  }else if(name){
    n.classList.add("item");n.dataset.set=c.set;
    n.append(el("span","caption-card",name));
  }else{
    n.classList.add("back");n.setAttribute("aria-label",t("Закрытая карта","Face down"));
  }
  n.title=[name,c.edition,c.seal,c.disabled?t("Ослаблена","Debuffed"):""].filter(Boolean).join(" · ");
  if(c.price!=null)n.append(el("strong","","$"+c.price));
  if(c.disabled)n.classList.add("debuff");
  if(c.edition)n.classList.add("foil");
  if(picked)n.classList.add("picked");
  if(interactive){
    n.type="button";
    n.setAttribute("aria-pressed",!!picked);
    n.onclick=()=>{
      if(busy)return;
      if(hand){
        if(selected.includes(c.id))selected=selected.filter(v=>v!==c.id);
        else if(selected.length<(snapshot.me.limit||5))selected.push(c.id);
      }else focus=focus===c.id?null:c.id;
      renderBoards();
    };
  }
  return n;
}
function row(title,list,kind,own){
  const block=el("section",kind),r=el("div","row");
  block.append(el("div","caption",title),r);
  if(!array(list).length)r.append(el("span","empty","—"));
  for(const c of array(list))r.append(card(c,kind,own));
  return block;
}
function tools(...controls) {const n=el("div","tools");n.append(...controls);return n}
function table(root,b,own,opponent){
  root.replaceChildren();
  const title=own?t("Мой стол","My table"):t("Соперник","Opponent");
  const goal=snapshot.me.goal||snapshot.me.lives;
  const points=Math.max(0,goal-(opponent?.lives??goal));
  const head=el("div","head");
  head.append(el("h2","",title),el("span","life",t("Очки ","Points ")+points+" / "+goal));
  root.append(head);
  if(!b||b.phase==="lobby"){
    const block=el("div","focus");
    if(own){
      block.append(el("h2","",t("Игра до "+goal+" очк.","First to "+goal)),
        el("p","",b.classic?t("Обычные боссы","Normal bosses"):t("PvP-боссы","PvP bosses")),
        el("p","",b.ready?t("Ожидаем старта ведущего","Waiting for the host to start"):b.differentSeeds?t("Разные сиды. Руки открыты.","Different seeds. Open hands."):t("Общий сид. Руки открыты.","Same seed. Open hands.")),
        tools(cmd("ready",b.ready?t("Отменить готовность","Unready"):t("Готов","Ready"),"gold")));
    }else block.append(el("h2","",t("Ведущий","Host")),el("p","",t("Стол появится после старта","Table appears when the match starts")));
    root.append(block);return;
  }
  const stats=el("div","stats");
  for(const [k,v] of [[t("Анте","Ante"),b.ante],[t("Руки","Hands"),b.hands],[t("Сбросы","Discards"),b.discards],[t("Колода","Deck"),b.deck]]){
    if(v==null)continue;
    const span=el("span","",k+" ");span.append(el("b","",v));stats.append(span);
  }
  stats.append(el("strong","","$"+b.cash));root.append(stats);
  const info=el("div","info"), blind=b.pvp?t("Дуэль","Duel"):b[lang]||b.en;
  info.append(el("span","",["play","select"].includes(b.phase)&&blind?blind:labels()[b.phase]));
  if(b.phase==="play"||b.phase==="reward"){
    info.append(el("b","",b.score||"0"));
    if(b.phase==="play" && Number(b.target)>0)info.append(el("em",""," / "+b.target));
  }
  root.append(info);
  const group=el("div","group");
  group.append(row(t("Джокеры","Jokers"),b.jokers,"jokers",own),row(t("Расходники","Consumables"),b.items,"items",own));
  root.append(group);
  const store=["shop","pack"].includes(b.phase);
  if(store||array(b.action).length)root.append(row(store?labels()[b.phase]:t("На столе","Played"),b.action,"action",own));
  if(own){
    const box=el("div","focus");
    if(b.phase==="select"){
      box.append(el("h2","",blind||labels().select),tools(cmd("select",b.pvp?(b.ready?t("Отменить","Unready"):t("Готов","Ready")):t("Выбрать блайнд","Select blind"),"gold")));
      if(b.skip)box.append(cmd("skip",t("Пропустить","Skip")));
    }else if(b.phase==="reward")box.append(cmd("cash",t("Забрать награду","Cash out"),"gold"));
    else if(b.phase==="over")box.append(el("h2","",b.won==null?labels().over:b.won?t("Победа","Victory"):t("Поражение","Defeat")));
    if(box.children.length)root.append(box);
    const found=kind=>array(b[kind]).find(x=>x.id===focus);
    const item=focus&&(found("jokers")||found("items")||(store&&found("action")));
    if(item){
      const actions=[];
      if(found("action"))actions.push(cmd(b.phase==="shop"?"buy":"pick",b.phase==="shop"?t("Купить","Buy")+" $"+item.price:t("Выбрать","Pick"),"gold",focus,b.phase==="shop"&&item.price>b.cash));
      else{
        if(found("items"))actions.push(cmd("use",t("Использовать","Use"),"light",focus));
        if(found("jokers"))actions.push(...moveButtons(focus));
        actions.push(cmd("sell",t("Продать","Sell")+" $"+item.sell,"coral",focus));
      }
      root.append(tools(...actions));
    }
    if(b.phase==="shop")root.append(tools(cmd("reroll",t("Обновить","Reroll")+" $"+b.reroll),cmd("next",t("Дальше","Next round"),"light")));
    if(b.phase==="pack")root.append(tools(cmd("pass",t("Пропустить набор","Skip pack"))));
  }
  if(array(b.hand).length||b.phase==="play")root.append(row(t("Рука","Hand"),b.hand,"hand",own));
  if(own&&b.phase==="play"){
    const empty=selected.length===0;
    root.append(tools(cmd("play",t("Сыграть","Play hand"),"blue",null,empty),
      cmd("rank",t("По рангу","Rank")),cmd("suit",t("По масти","Suit")),
      cmd("discard",t("Сбросить","Discard"),"coral",null,empty||b.discards<=0)));
    if(selected.length===1)root.append(tools(...moveButtons(selected[0])));
  }
}
function moveButtons(id){
  return [cmd("left",t("Левее","Move left"),"",id),cmd("right",t("Правее","Move right"),"",id)];
}
function renderBoards(){
  if(!snapshot)return;
  table($("you"),snapshot.me,true,snapshot.other);
  table($("them"),snapshot.other,false,snapshot.me);
}
function render(){
  const l=labels();
  document.documentElement.lang=lang;
  $("status").textContent=l[mode];
  $("status").dataset.live=mode==="live";
  for(const button of $("lang").children)button.setAttribute("aria-pressed",button.dataset.lang===lang);
  $("start").hidden=!!snapshot;$("match").hidden=!snapshot;
  const waiting=["retry","connecting","live"].includes(mode);
  $("entry").hidden=waiting;$("back").hidden=!waiting;
  $("title").textContent=waiting?t("Заходим за стол","Joining the table"):t("Дуэль на двоих","Head to head");
  $("help").textContent=waiting?t("Оставьте вкладку открытой. Ведущий должен быть в игре. Если связь не появится, попросите новую ссылку.","Keep this tab open and the host in game. If the connection fails, ask for a new link."):t("Ведущий создаёт ссылку для браузера в меню «Дуэль 1x1». Откройте её или вставьте сюда.","Ask the host to open DUEL 1v1 and choose Browser guest. Open the link or paste it below.");
  $("join").textContent=t("Войти","Join");
  $("back").textContent=t("Другая ссылка","Change link");
  $("code").placeholder=t("Ссылка или код приглашения","Link or invite code");
  $("code").setAttribute("aria-label",$("code").placeholder);
  renderBoards();
}
function receive(msg,pending){
  if(snapshot && (msg.me.phase!==snapshot.me.phase||msg.ack!==snapshot.ack)){
    selected=[];focus=null;
  }
  selected=selected.filter(id=>array(msg.me.hand).some(c=>c.id===id));
  if(msg.error&&msg.ack>warned){
    warned=msg.ack;
    $("notice").textContent=msg.error==="stale"?t("Стол обновился. Повторите ход.","Table updated. Try again."):t("Этот ход сейчас недоступен","That move is unavailable");
    setTimeout(()=>$("notice").textContent="",2600);
  }
  if(snapshot && snapshot.rev===msg.rev && busy===pending && snapshot.ack===msg.ack){
    snapshot=msg;table($("them"),msg.other,false,msg.me);return;
  }
  snapshot=msg;busy=pending;render();
}
async function enter(code){
  if(conn)conn.close();
  try{conn=await openTable(code,receive,s=>{mode=s;render()})}
  catch{mode="invalid";render()}
}
$("lang").onclick=e=>{
  if(e.target.dataset.lang){
    lang=e.target.dataset.lang;
    localStorage.setItem("duel-lang",lang);
    render();
  }
};
$("entry").onsubmit=e=>{e.preventDefault();enter($("code").value)};
$("back").onclick=()=>{conn?.close();history.replaceState(null,"",location.pathname);mode="idle";render()};
for(const c of [{rank:"King",suit:"Spades"},{rank:"Ace",suit:"Diamonds"},{set:"Joker",key:"guest"},{rank:"Queen",suit:"Clubs"},{rank:"Ace",suit:"Hearts"}]){
  $("fan").append(pixelCard(c));
}
animateFelt();
render();
if(location.hash)enter(location.hash);
window.addEventListener("hashchange",()=>{
  conn?.close();snapshot=null;busy=false;selected=[];focus=null;warned=0;mode="idle";render();
  if(location.hash)enter(location.hash);
});
