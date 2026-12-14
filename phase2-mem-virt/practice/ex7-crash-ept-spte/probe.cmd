gdb set $kvm = (struct kvm *)@KVM_ADDR@
p shadow_dirty_mask
p $kvm->arch.tdp_mmu_roots.next
p $kvm->arch.tdp_mmu_roots.prev
gdb set $sp0 = (struct kvm_mmu_page *)((char *)$kvm->arch.tdp_mmu_roots.next - (unsigned long)&((struct kvm_mmu_page *)0)->link)
p $sp0->role.word
p $sp0->gfn
p $sp0->spt
p $sp0->tdp_mmu_page
p $sp0->tdp_mmu_root_count.refs.counter
p/x $sp0->spt[0]
p/x $sp0->spt[1]
