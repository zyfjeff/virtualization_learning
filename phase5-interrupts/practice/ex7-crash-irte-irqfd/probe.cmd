gdb set $kvm = (struct kvm *)@KVM_ADDR@
p $kvm->irq_routing
p $kvm->irq_routing->nr_rt_entries
p $kvm->irqfds.items.next
gdb set $irqfd = (struct kvm_kernel_irqfd *)((char *)$kvm->irqfds.items.next - (unsigned long)&((struct kvm_kernel_irqfd *)0)->list)
p $irqfd->gsi
p $irqfd->consumer.token
p $irqfd->producer.token
gdb set $vcpu0 = (struct kvm_vcpu *)@VCPU0_ADDR@
gdb set $vmx0 = (struct vcpu_vmx *)((char *)$vcpu0 - (unsigned long)&((struct vcpu_vmx *)0)->vcpu)
p $vmx0->pi_desc.control
