const {chromium}=require('playwright');const {spawn}=require('child_process');const path=require('path');
(async()=>{
  require('fs').mkdirSync(path.join(__dirname,'out'),{recursive:true}); const mode=process.argv[2]; const b=await chromium.launch(); const p=await b.newPage({viewport:{width:1920,height:1080}});
  p.on('pageerror',e=>console.error('PAGE ERR',e.message));
  await p.goto('file://'+path.resolve(__dirname,'promo.html')); await p.evaluate(()=>window.ready);
  if(mode==='stills'){ const ts=process.argv[3].split(',').map(Number);
    for(const t of ts){await p.evaluate(t=>render(t),t); await p.screenshot({path:path.join(__dirname,'out',`still_${t}.jpg`),type:'jpeg',quality:85});} }
  else { const fps=30,dur=await p.evaluate(()=>DUR),n=Math.round(fps*dur);
    const ff=spawn('ffmpeg',['-y','-loglevel','error','-f','image2pipe','-framerate',''+fps,'-c:v','mjpeg','-i','-','-c:v','libx264','-preset','medium','-crf','18','-pix_fmt','yuv420p',path.join(__dirname,'out','video.mp4')],{stdio:['pipe','inherit','inherit']});
    for(let i=0;i<n;i++){await p.evaluate(t=>render(t),i/fps); const buf=await p.screenshot({type:'jpeg',quality:93});
      if(!ff.stdin.write(buf)) await new Promise(r=>ff.stdin.once('drain',r)); if(i%150===0)console.log('frame',i);}
    ff.stdin.end(); await new Promise(r=>ff.on('close',r)); }
  await b.close();
})();
