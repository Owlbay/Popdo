"""pix2text-mfr-1.5 (MIT) 的 ONNX 权重 → CoreML。encoder: 图 → 交叉注意力的键值；decoder: 一步一个词，键值缓存定长。"""
import sys,re,math,numpy as np,onnx,torch,torch.nn as nn,torch.nn.functional as F,coremltools as ct
from onnx import numpy_helper as H
enc_onnx,dec_onnx,out=sys.argv[1:4]; N=512
def weights(path):
    g=onnx.load(path).graph; I={i.name.replace('__fp16_storage',''):H.to_array(i).astype(np.float32) for i in g.initializer}; W={}
    for k,v in I.items():
        if not k.startswith('onnx::'): W[k]=v
    for n in g.node:
        if n.op_type=='MatMul':
            for x in n.input:
                if x.startswith('onnx::MatMul') and x in I: W[n.name.strip('/').rsplit('/MatMul',1)[0].replace('/','.')+'.weight']=I[x].T
    return {k:torch.from_numpy(np.array(v)) for k,v in W.items()}
E,D=weights(enc_onnx),weights(dec_onnx)
def lin(W,p,bias=True):
    w=W[p+'.weight']; m=nn.Linear(w.shape[1],w.shape[0],bias=bias); m.weight.data=w
    if bias: m.bias.data=W[p+'.bias']
    return m
def norm(W,p,eps): m=nn.LayerNorm(W[p+'.weight'].shape[0],eps=eps); m.weight.data=W[p+'.weight']; m.bias.data=W[p+'.bias']; return m
class EL(nn.Module):
    def __init__(s,i):
        super().__init__(); p=f'encoder.layer.{i}.'
        s.q,s.k,s.v=[lin(E,p+'attention.attention.'+x) for x in('query','key','value')]; s.o=lin(E,p+'attention.output.dense')
        s.a,s.b=lin(E,p+'intermediate.dense'),lin(E,p+'output.dense'); s.n1,s.n2=norm(E,p+'layernorm_before',1e-6),norm(E,p+'layernorm_after',1e-6)
    def forward(s,x):
        h=s.n1(x); f=lambda t:t.reshape(1,578,6,64).transpose(1,2)
        a=torch.softmax(f(s.q(h))@f(s.k(h)).transpose(2,3)*(1/8.),-1)@f(s.v(h))
        x=x+s.o(a.transpose(1,2).reshape(1,578,384)); return x+s.b(F.gelu(s.a(s.n2(x))))
class Enc(nn.Module):
    def __init__(s):
        super().__init__(); s.p=nn.Conv2d(3,384,16,16); s.p.weight.data=E['embeddings.patch_embeddings.projection.weight']; s.p.bias.data=E['embeddings.patch_embeddings.projection.bias']
        s.register_buffer('head',torch.cat([E['embeddings.cls_token'],E['embeddings.distillation_token']],1)); s.register_buffer('pos',E['embeddings.position_embeddings'])
        s.l=nn.ModuleList(EL(i) for i in range(12)); s.n=norm(E,'layernorm',1e-6)
        s.ck=nn.ModuleList(lin(D,f'decoder.decoder.layers.{i}.encoder_attn.k_proj') for i in range(6)); s.cv=nn.ModuleList(lin(D,f'decoder.decoder.layers.{i}.encoder_attn.v_proj') for i in range(6))
    def forward(s,image):
        x=s.p(image).flatten(2).transpose(1,2); x=torch.cat([s.head,x],1)+s.pos
        for l in s.l: x=l(x)
        x=s.n(x); f=lambda t:t.reshape(1,578,8,32).transpose(1,2)
        return torch.cat([f(m(x)) for m in s.ck],0),torch.cat([f(m(x)) for m in s.cv],0)
class DL(nn.Module):
    def __init__(s,i):
        super().__init__(); p=f'decoder.decoder.layers.{i}.'
        s.q,s.k,s.v,s.o=[lin(D,p+'self_attn.'+x) for x in('q_proj','k_proj','v_proj','out_proj')]; s.cq,s.co=lin(D,p+'encoder_attn.q_proj'),lin(D,p+'encoder_attn.out_proj')
        s.a,s.b=lin(D,p+'fc1'),lin(D,p+'fc2'); s.n1,s.n2,s.n3=[norm(D,p+x,1e-5) for x in('self_attn_layer_norm','encoder_attn_layer_norm','final_layer_norm')]
    def forward(s,x,pk,pv,ck,cv,mask):
        f=lambda t:t.reshape(1,1,8,32).transpose(1,2); k,v=f(s.k(x)),f(s.v(x)); sc=1/math.sqrt(32)
        a=torch.softmax(f(s.q(x))@torch.cat([pk,k],2).transpose(2,3)*sc+mask,-1)@torch.cat([pv,v],2)
        x=s.n1(x+s.o(a.transpose(1,2).reshape(1,1,256)))
        a=torch.softmax(f(s.cq(x))@ck.transpose(2,3)*sc,-1)@cv
        x=s.n2(x+s.co(a.transpose(1,2).reshape(1,1,256))); return s.n3(x+s.b(F.relu(s.a(x)))),k,v
class Dec(nn.Module):
    def __init__(s):
        super().__init__(); s.e=nn.Embedding(1868,256); s.e.weight.data=D['decoder.model.decoder.embed_tokens.weight']; s.register_buffer('pos',D['decoder.model.decoder.embed_positions.weight'][2:2+N].clone())
        s.n=norm(D,'decoder.model.decoder.layernorm_embedding',1e-5); s.l=nn.ModuleList(DL(i) for i in range(6)); s.out=lin(D,'decoder.output_projection',False)
    def forward(s,token,position,past_k,past_v,cross_k,cross_v,mask):
        x=s.n(s.e(token)*16.+s.pos[position.long()].unsqueeze(0)); K,V=[],[]
        for i,l in enumerate(s.l): x,k,v=l(x,past_k[i:i+1],past_v[i:i+1],cross_k[i:i+1],cross_v[i:i+1],mask); K.append(k); V.append(v)
        p=torch.softmax(s.out(x)[0,0],-1); t=torch.argmax(p); return t.reshape(1),p.max().reshape(1),torch.cat(K,0),torch.cat(V,0)
# 名字对照：ONNX 里带偏置与归一化的都在 decoder.model.decoder 下，乘法节点在 decoder.decoder 下。
for k in list(D):
    if k.startswith('decoder.model.decoder.'): D[k.replace('decoder.model.decoder.','decoder.decoder.')]=D[k]
if __name__=='__main__':
    enc,dec=Enc().eval(),Dec().eval(); img=torch.zeros(1,3,384,384)
    a=(torch.tensor([[1]],dtype=torch.int32),torch.tensor([0],dtype=torch.int32),torch.zeros(6,8,N,32),torch.zeros(6,8,N,32),torch.zeros(6,8,578,32),torch.zeros(6,8,578,32),torch.zeros(1,1,1,N+1))
    with torch.no_grad(): te,td=torch.jit.trace(enc,img),torch.jit.trace(dec,a)
    f16=np.float16; T=lambda n,s,t=f16:ct.TensorType(name=n,shape=s,dtype=t)
    kw=dict(minimum_deployment_target=ct.target.macOS15,compute_precision=ct.precision.FLOAT16,compute_units=ct.ComputeUnit.CPU_AND_GPU)
    me=ct.convert(te,inputs=[T('image',(1,3,384,384))],outputs=[T('cross_k',None) if 0 else ct.TensorType(name='cross_k',dtype=f16),ct.TensorType(name='cross_v',dtype=f16)],**kw)
    md=ct.convert(td,inputs=[T('token',(1,1),np.int32),T('position',(1,),np.int32),T('past_k',(6,8,N,32)),T('past_v',(6,8,N,32)),T('cross_k',(6,8,578,32)),T('cross_v',(6,8,578,32)),T('mask',(1,1,1,N+1))],
        outputs=[ct.TensorType(name='next',dtype=np.int32),ct.TensorType(name='probability',dtype=f16),ct.TensorType(name='new_k',dtype=f16),ct.TensorType(name='new_v',dtype=f16)],**kw)
    import coremltools.optimize.coreml as o
    c=o.OptimizationConfig(global_config=o.OpLinearQuantizerConfig(mode='linear_symmetric',weight_threshold=2048))
    for n,m in(('encoder',me),('decoder',md)):
        m.save(f'{out}/{n}-f16.mlpackage'); q=o.linear_quantize_weights(m,c); q.save(f'{out}/{n}-q8.mlpackage')
