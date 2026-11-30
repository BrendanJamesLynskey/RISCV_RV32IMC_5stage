// Exercise 2 of doc/verification/04-uvm.md: a factory override for an error-injecting driver.
//
// irq_driver (tests/uvm/env/brv32p_agents.svh) pulses GPIO pin 0 for `width` clocks. The GPIO block synchronises
// the pin with two flops and sets its pending bit on a rising edge, so a one-clock pulse is the edge case: it must
// still be seen, or the design is wrong about a real signal.
//
// Write `irq_driver_glitch extends irq_driver`: its run_phase must be the parent's behaviour with one change, the
// pulse width forced to 1 for every request. Then write `t_irq_glitch extends t_irq_ext` whose build_phase, before
// it creates the environment, asks the factory to build irq_driver_glitch wherever an irq_driver is created.
// You do not edit the agent or the environment: that is the point of the factory.
//
// Use: `uvm_component_utils, `uvm_component_utils, set_type_override_by_type, irq_driver::get_type().

// your classes here
