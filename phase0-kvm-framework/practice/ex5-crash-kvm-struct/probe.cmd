gdb set $kvm = (struct kvm *)@KVM_ADDR@
gdb set $vcpu0 = (struct kvm_vcpu *)@VCPU0_ADDR@
p $kvm->userspace_pid
p $kvm->created_vcpus
p $kvm->online_vcpus.counter
p $kvm->memslots[0]
p &$kvm->__memslots[0][0]
p &$kvm->__memslots[0][1]
p $kvm->memslots[0]->generation
p $kvm->memslots[0]->node_idx
p $vcpu0->requests
p $vcpu0->vcpu_id
list -H -s kvm.userspace_pid -l kvm.vm_list vm_list
