gdb set $bus0 = (struct pci_bus *)((char *)pci_root_buses.next - (unsigned long)&((struct pci_bus *)0)->node)
p $bus0->number
p $bus0->busn_res.end
gdb set $cb = (struct pci_bus *)((char *)$bus0->children.next - (unsigned long)&((struct pci_bus *)0)->node)
p $cb
p $cb->number
p $cb->self
p $cb->self->subordinate
p $cb->self->subordinate->number
p $cb->self->devfn
p $cb->self->bus->number
p $cb->self->acs_cap
p $cb->self->ats_cap
p $cb->self->is_virtfn
dev -p
