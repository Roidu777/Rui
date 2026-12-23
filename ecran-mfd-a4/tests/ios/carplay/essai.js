(()=>{
 const rate=8000, n=rate*60, b=new ArrayBuffer(44+n), v=new DataView(b), s=(o,t)=>{ for(let i=0;i<t.length;i++) v.setUint8(o+i,t.charCodeAt(i)); };
 s(0,'RIFF'); v.setUint32(4,36+n,true); s(8,'WAVEfmt '); v.setUint32(16,16,true); v.setUint16(20,1,true); v.setUint16(22,1,true);
 v.setUint32(24,rate,true); v.setUint32(28,rate,true); v.setUint16(32,1,true); v.setUint16(34,8,true); s(36,'data'); v.setUint32(40,n,true);
 new Uint8Array(b,44).fill(128);
 const a=new Audio(URL.createObjectURL(new Blob([b],{type:'audio/wav'}))); a.loop=true;
 const st=[]; const say=m=>{ st.push(m); MFD.log(m); };
 a.play().then(()=>say('son en route'),e=>say('son refusé : '+e));
 const c=document.createElement('canvas'); c.width=c.height=600; const x=c.getContext('2d'); let i=0;
 setInterval(()=>{ i++; const bo=(Math.sin(i/6)*1.2).toFixed(2);
  x.fillStyle='#020604'; x.fillRect(0,0,600,600); x.fillStyle='#3dff9a'; x.textAlign='center'; x.font='bold 190px monospace'; x.fillText(bo,300,300);
  x.font='60px monospace'; x.fillText('HUILE 92  EAU 90',300,480); x.fillText('n° '+i,300,90);
  navigator.mediaSession.metadata=new MediaMetadata({title:'BOOST '+bo+' bar',artist:'HUILE 92 °C · EAU 90 °C',album:'MFD A4 · '+i,artwork:[{src:c.toDataURL('image/jpeg',.85),sizes:'600x600',type:'image/jpeg'}]});
 },1000);
 for(const k of ['play','pause','nexttrack','previoustrack']) navigator.mediaSession.setActionHandler(k,()=>say('bouton '+k));
 showPage('p-set');
})()
