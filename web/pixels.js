"use strict";
// Original 48 × 68 pixel illustrations. All drawing is local to the page.
const suitsArt={
  Hearts:["0110110","1111111","1111111","1111111","0111110","0011100","0001000"],
  Diamonds:["0001000","0011100","0111110","1111111","0111110","0011100","0001000"],
  Spades:["0001000","0011100","0111110","1111111","1111111","1101011","0011100"],
  Clubs:["0011100","0011100","0001000","1101011","1111111","1101011","0011100"]
};
const lettering={
 A:"01110 10001 10001 11111 10001 10001 10001",K:"10001 10010 10100 11000 10100 10010 10001",
 Q:"01110 10001 10001 10001 10101 10010 01101",J:"00111 00010 00010 00010 00010 10010 01100",
 2:"01110 10001 00001 00010 00100 01000 11111",3:"11110 00001 00001 01110 00001 00001 11110",
 4:"00010 00110 01010 10010 11111 00010 00010",5:"11111 10000 10000 11110 00001 00001 11110",
 6:"00110 01000 10000 11110 10001 10001 01110",7:"11111 00001 00010 00010 00100 00100 00100",
 8:"01110 10001 10001 01110 10001 10001 01110",9:"01110 10001 10001 01111 00001 00010 01100",
 10:"0100110 1101001 0101001 0101001 0101001 0101001 1110110"
};
const pipLayout={
 2:[1,13],3:[1,7,13],4:[0,2,12,14],5:[0,2,7,12,14],6:[0,2,6,8,12,14],
 7:[0,2,4,6,8,12,14],8:[0,2,4,6,8,10,12,14],
 9:[0,2,3,5,7,9,11,12,14],10:[0,2,3,5,4,9,11,10,12,14]
};
const artCache=new Map();
function pixelCard(c){
  const key=[c.rank,c.suit,c.key,c.edition,c.seal,c.set].join("~");
  if(!artCache.has(key)){
    const art=document.createElement("canvas");art.width=48;art.height=68;
    const g=art.getContext("2d");
    const rect=(x,y,w,h,color)=>{g.fillStyle=color;g.fillRect(x,y,w,h)};
    function stamp(pattern,x,y,palette,zoom=1){
      pattern.forEach((row,dy)=>[...row].forEach((v,dx)=>{
        if(palette[v])rect(x+dx*zoom,y+dy*zoom,zoom,zoom,palette[v]);
      }));
    }
    function flipped(fn){g.save();g.translate(48,68);g.rotate(Math.PI);fn();g.restore()}
    let seed=19;
    for (const ch of key)seed=(seed*31+ch.charCodeAt(0))>>>0;
    const ink="#172b39",white="#fff9e9",gold="#ffbf41",red="#e73f4a";
    const suit=suitsArt[c.suit], rank=ranks[c.rank]||c.rank;
    if(suit&&lettering[rank]){
      const color=({Hearts:red,Diamonds:"#ed562f",Spades:"#182b3c",Clubs:"#163e43"})[c.suit];
      rect(0,0,48,68,c.key==="m_steel"?"#cfdfeb":c.key==="m_gold"?"#ffe092":white);
      const corner=()=>{
        stamp(lettering[rank].split(" "),3,3,{1:color});
        stamp(suit,rank==="10"?3:2,12,{1:color});
      };
      if(rank==="A"){
        stamp(suit,10,20,{1:color},4);
        stamp(suit,17,27,{1:white},2);
        stamp(suit,20,30,{1:color});
      }else if(pipLayout[rank]){
        for(const slot of pipLayout[rank]){
          const col=slot%3,row=Math.floor(slot/3);
          const y=rank>=9&&col!==1?[6,22,30,39,55][row]:[6,18,30,43,55][row];
          stamp(row>2?[...suit].reverse():suit,11+col*9,y,{1:color});
        }
      }else{
        const court=()=>{
          const p={X:ink,g:gold,f:"#ffcf9e",w:white,h:rank==="Q"?"#a74f46":"#613738",r:color,b:"#5389af"};
          const hat=rank==="K"?["g000g000g","gg0ggg0gg","ggggggggg","XgggrgggX"]:
            rank==="Q"?["000ggg000","0g0grg0g0","0ggggggg0","ggrgggrgg"]:["0000000rr","00rrrrrrg","0rrrrrrr0","ggggggggg"];
          stamp([...hat,"XhhhhhhhX","0hhffffh0","0hfXffXf0","0hffffff0",rank==="K"?"0hfhXhhf0":"0hfrrfff0",rank==="Q"?"hhgffffgh":"0hhffffh0","0ggrwwrgg","rggrrrrgg","rrgbggbgr"],15,8,p,2);
          rect(12,32,24,2,ink);
          stamp(suit,28,23,{1:color});
        };
        rect(12,5,24,58,"#f6e2bd");court();flipped(court);
      }
      corner();flipped(corner);
      if(c.seal){rect(28,46,10,10,ink);rect(29,47,8,8,gold);rect(31,49,4,4,red)}
    }else if(c.set||c.en){
      const colors=[["#9f2242","#ff6863","#52d2b0"],["#333970","#859bf9","#ffbf66"],["#106178","#20cdc8","#f3dc77"],["#70376b","#e884bc","#ffdb8d"],["#89482e","#ff9054","#86dee8"]];
      const [dark,light,accent]=colors[seed%colors.length];
      rect(0,0,48,68,dark);rect(2,2,44,64,accent);rect(3,3,42,62,dark);
      const star=(x,y,s,col)=>{rect(x-s,y,2*s+1,1,col);rect(x,y-s,1,s*2+1,col)};
      for(let i=0;i<22;i++)star(5+((i*13+seed)%38),6+((i*i*5+seed+i)%40),i%3===1?1:0,i%4?light:accent);
      const p={X:ink,a:accent,b:light,g:gold,f:white,r:red,d:dark};
      if(c.set==="Joker"){
        const face=[
          "00000000gga00000000","00000ggabbbb0000000","0000abbabbbba000000",
          "0bbbbbbabbbbaaaaaa0","0bbbbbbabbbbaaaaaa0","bb00abbabbbbaaa00aa",
          "g000ggggggggggg000g","000XXfffffffffXX000","000XafffffffffaX000",
          "000XafXXfffXXfaX000","000XafXXfrfXXfaX000","000XafffrrrfffaX000",
          "0000XfXfffffXfX0000","0000XffXXXXXffX0000","00000XfffffffX00000",
          "000gbbXXfffXXaag000","0000bbbXgggXaaa0000","00000ggbbbaagg00000"];
        if(seed%3===1)face[9]="000XafffffffXfaX000";
        if(seed%3===2)face[13]="0000XfffrrrfffX0000";
        stamp(face,5,7,p,2);
        stamp(Object.values(suitsArt)[seed%4],20,10,{1:gold});
      }else if(c.set==="Planet"||c.set==="Spectral"){
        for(let y=-14;y<=14;y++)for(let x=-14;x<=14;x++)if(x*x+y*y<197)rect(24+x,25+y,1,1,x+y< -8?white:x+y<9?light:ink);
        for(let x=-19;x<20;x++)rect(x+24,24-Math.floor(x*.38),1,3,accent);
      }else{
        rect(10,9,28,33,ink);rect(12,10,24,30,light);rect(12,12,24,2,accent);rect(12,36,24,2,accent);
        stamp(Object.values(suitsArt)[seed%4],14,15,{1:dark},3);
        stamp(Object.values(suitsArt)[seed%4],21,22,{1:white});
        star(10,9,4,white);star(37,41,3,gold);
      }
      rect(3,46,42,19,ink);rect(3,45,42,1,accent);
    }else{
      rect(0,0,48,68,white);rect(2,2,44,64,"#842940");
      for(let i=4;i<44;i+=4)for(let j=4;j<64;j+=4)rect(i,j,3,3,(i+j)%8?"#bd3855":"#f58264");
      stamp(suitsArt.Spades,10,20,{1:ink},4);
      stamp(suitsArt.Spades,17,27,{1:gold},2);
    }
    if(artCache.size>320)artCache.clear();
    artCache.set(key,art);
  }
  const original=artCache.get(key), copy=original.cloneNode();
  copy.getContext("2d").drawImage(original,0,0);copy.setAttribute("aria-hidden","true");
  return copy;
}
function animateFelt(){
  const canvas=document.getElementById("felt"),ctx=canvas.getContext("2d");
  const w=canvas.width=210,h=canvas.height=122,im=ctx.createImageData(w,h);
  let last=-1000;
  function paint(ms){
    if(ms-last>110){
      const t=ms*.00024;
      for(let y=0,k=0;y<h;y++)for(let x=0;x<w;x++,k+=4){
        const a=x/w*3.4-1.7,b=y/h*2-1;
        const r=Math.sqrt(a*a+b*b),theta=Math.atan2(b,a);
        const swirl=Math.sin(3*theta+7*r-t+Math.sin(6*a+t)*.63+Math.cos(b*7-t)*.62);
        const v=.5+.5*Math.sin(4*swirl+2*r+t);
        im.data[k]=9+v*14;im.data[k+1]=71+v*45;im.data[k+2]=62+v*30;im.data[k+3]=255;
      }
      ctx.putImageData(im,0,0);last=ms;
    }
    if(!matchMedia("(prefers-reduced-motion: reduce)").matches)requestAnimationFrame(paint);
  }
  paint(0);
}
