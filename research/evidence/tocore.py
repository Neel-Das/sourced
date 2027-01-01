import sys,torch,coremltools as ct,coremltools.optimize.coreml as co,numpy as np,time,json
from transformers import AutoModelForSequenceClassification as M
src,dst,ML,bits=sys.argv[1],sys.argv[2],int(sys.argv[3]),int(sys.argv[4])
m=M.from_pretrained(src,attn_implementation='eager').eval().float(); b=m.bert; n=b.config.num_attention_heads
class W(torch.nn.Module):
    def __init__(s): super().__init__(); s.m=m
    def forward(s,ids,mask,parts):
        e=b.embeddings; x=e.word_embeddings(ids)+e.token_type_embeddings(parts)+e.position_embeddings.weight[:ML].unsqueeze(0); x=e.LayerNorm(x)
        k=(1.0-mask.float()).reshape(1,1,1,ML)*-1e4
        for l in b.encoder.layer:
            a=l.attention.self; d=x.shape[-1]//n; sp=lambda t:t.reshape(1,ML,n,d).transpose(1,2)
            w=torch.softmax(sp(a.query(x))@sp(a.key(x)).transpose(-1,-2)/d**.5+k,-1); h=(w@sp(a.value(x))).transpose(1,2).reshape(1,ML,n*d)
            x=l.attention.output.LayerNorm(l.attention.output.dense(h)+x); x=l.output.LayerNorm(l.output.dense(torch.nn.functional.gelu(l.intermediate.dense(x)))+x)
        return m.classifier(torch.tanh(b.pooler.dense(x[:,0])))
w=W().eval(); ids=torch.randint(5,900,(1,ML)); mask=torch.ones(1,ML,dtype=torch.long); mask[:,200:]=0; pt=torch.zeros(1,ML,dtype=torch.long); pt[:,10:200]=1
with torch.no_grad(): print('wrapper gap',float((w(ids,mask,pt)-m(input_ids=ids,attention_mask=mask,token_type_ids=pt).logits).abs().max())); t=torch.jit.trace(w,(ids,mask,pt))
c=ct.convert(t,inputs=[ct.TensorType(k,(1,ML),dtype=np.int32) for k in('ids','mask','parts')],outputs=[ct.TensorType('scores',dtype=np.float32)],minimum_deployment_target=ct.target.iOS17,compute_precision=ct.precision.FLOAT16,compute_units=ct.ComputeUnit.CPU_ONLY)
if bits==8: c=co.linear_quantize_weights(c,co.OptimizationConfig(co.OpLinearQuantizerConfig(mode='linear_symmetric')))
elif bits<8: c=co.palettize_weights(c,co.OptimizationConfig(co.OpPalettizerConfig(mode='kmeans',nbits=bits,granularity='per_grouped_channel',group_size=16)))
c.save(dst); p=c.predict(dict(ids=ids.numpy().astype(np.int32),mask=mask.numpy().astype(np.int32),parts=pt.numpy().astype(np.int32)))['scores']; print('core',p,'torch',w(ids,mask,pt).detach().numpy())
