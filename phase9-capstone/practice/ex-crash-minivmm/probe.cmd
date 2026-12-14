gdb set $kvm = (struct kvm *)@KVM_ADDR@
p $kvm->userspace_pid
p $kvm->created_vcpus
p $kvm->arch.vpic
p $kvm->arch.vioapic
p $kvm->ioeventfds.next
p &$kvm->ioeventfds
p $kvm->irq_routing->nr_rt_entries
